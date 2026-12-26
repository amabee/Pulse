import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'network.dart';

/// Same guest-side code as Vestra on the computer, so extensions see the same
/// `host` object and the same entry points.
const _bootstrap = r'''
import * as extension from "vestra:extension";

function lift(nativeCall) {
  return async (...args) => {
    try {
      return JSON.parse(await nativeCall(...args));
    } catch (reason) {
      throw new Error(typeof reason === "string" ? reason : String((reason && reason.message) || reason));
    }
  };
}

const host = { log: (level, message) => __nativeLog(String(level), String(message)) };
if (typeof __nativeFetch === "function") {
  const call = lift(__nativeFetch);
  host.fetch = (request) => call(JSON.stringify(request ?? {}));
}

let activated = null;
async function exportsOf() {
  if (activated === null) {
    if (typeof extension.activate !== "function") {
      throw new Error("Extension does not export an activate() function.");
    }
    const result = await extension.activate({ host, manifest: __manifest });
    if (result === null || typeof result !== "object") {
      throw new Error("activate() must return an object of methods.");
    }
    activated = result;
  }
  return activated;
}

globalThis.__vestra = {
  async methods() {
    const api = await exportsOf();
    return JSON.stringify(Object.keys(api).filter((key) => typeof api[key] === "function"));
  },
  async invoke(method, argsJson) {
    const api = await exportsOf();
    const fn = api[method];
    if (typeof fn !== "function") throw new Error("No such method: " + method);
    const value = await fn(...JSON.parse(argsJson));
    return JSON.stringify(value === undefined ? null : value);
  },
};
''';

const _memoryBytes = 64 * 1024 * 1024;

final _lib = DynamicLibrary.open('libvestra_js.so');
final _new = _lib.lookupFunction<
    Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Int, Int64),
    Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, int, int)>('vx_new');
final _free = _lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('vx_free_vm');
final _result = _lib.lookupFunction<Pointer<Utf8> Function(Pointer<Void>),
    Pointer<Utf8> Function(Pointer<Void>)>('vx_result');
final _call = _lib.lookupFunction<
    Void Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Int),
    void Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, int)>('vx_call');
final _pump = _lib.lookupFunction<Int Function(Pointer<Void>), int Function(Pointer<Void>)>('vx_pump');
final _take = _lib.lookupFunction<
    Int Function(Pointer<Void>, Pointer<Int>, Pointer<Pointer<Utf8>>),
    int Function(Pointer<Void>, Pointer<Int>, Pointer<Pointer<Utf8>>)>('vx_take');
final _settle = _lib.lookupFunction<Void Function(Pointer<Void>, Int, Int, Pointer<Utf8>),
    void Function(Pointer<Void>, int, int, Pointer<Utf8>)>('vx_settle');

class ExtensionException implements Exception {
  ExtensionException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One running extension, on its own thread so a stuck one never freezes the UI.
class Extension {
  Extension._(this._isolate, this._commands, this.manifest);

  final Isolate _isolate;
  final SendPort _commands;
  final Map<String, dynamic> manifest;

  String get name => manifest['name'] as String;

  static Future<Extension> load(Map<String, dynamic> manifest, String source) async {
    final ready = ReceivePort();
    final isolate = await Isolate.spawn(_worker, (ready.sendPort, jsonEncode(manifest), source));
    final first = await ready.first;
    if (first is String) {
      isolate.kill(priority: Isolate.immediate);
      throw ExtensionException(first);
    }
    return Extension._(isolate, first as SendPort, manifest);
  }

  Future<dynamic> _send(String entry, String a, String b, Duration timeout) async {
    final reply = ReceivePort();
    _commands.send((reply.sendPort, entry, a, b, timeout.inMilliseconds));
    final (bool ok, String text) = await reply.first as (bool, String);
    if (!ok) throw ExtensionException(text);
    return jsonDecode(text);
  }

  Future<List<String>> methods() async =>
      (await _send('methods', '', '', const Duration(seconds: 10)) as List).cast<String>();

  Future<dynamic> call(String method, List<Object?> args,
          {Duration timeout = const Duration(seconds: 20)}) =>
      _send('invoke', method, jsonEncode(args), timeout);

  Future<void> close() async {
    final done = ReceivePort();
    _commands.send(done.sendPort);
    await done.first;
    _isolate.kill();
  }
}

T _withText<T>(String text, T Function(Pointer<Utf8>) use) {
  final pointer = text.toNativeUtf8();
  try {
    return use(pointer);
  } finally {
    malloc.free(pointer);
  }
}

void _worker((SendPort, String, String) input) {
  final (ready, manifestJson, source) = input;
  final manifest = jsonDecode(manifestJson) as Map<String, dynamic>;
  final permissions = (manifest['permissions'] as List).cast<String>().toSet();
  final fetcher = BrokeredFetch(
    hosts: (manifest['hosts'] as List).cast<String>().map((h) => h.toLowerCase()).toSet(),
    permissions: permissions,
  );

  final vm = _withText(
      source,
      (s) => _withText(
          jsonEncode({'id': manifest['id']}),
          (m) => _withText(_bootstrap,
              (b) => _new(s, m, b, permissions.contains('network') ? 1 : 0, _memoryBytes))));
  final error = _result(vm).toDartString();
  if (error.isNotEmpty) {
    _free(vm);
    ready.send(error);
    return;
  }

  final commands = ReceivePort();
  var open = true;
  Future<void> queue = Future.value();

  Future<(bool, String)> run(String entry, String a, String b, int timeout) async {
    _withText(a, (x) => _withText(b, (y) => _withText(entry, (e) => _call(vm, e, x, y, timeout))));
    final kind = calloc<Int>();
    final payload = calloc<Pointer<Utf8>>();
    var wake = Completer<void>();
    try {
      for (;;) {
        final state = _pump(vm);
        for (var id = _take(vm, kind, payload); id != 0; id = _take(vm, kind, payload)) {
          final request = id;
          if (kind.value != 1) {
            _withText('', (t) => _settle(vm, request, 1, t));
            continue;
          }
          final text = payload.value.toDartString();
          unawaited(() async {
            var ok = true;
            String answer;
            try {
              answer = jsonEncode(await fetcher(jsonDecode(text) as Map<String, dynamic>));
            } catch (e) {
              ok = false;
              answer = e is NetworkDenied ? e.message : 'The request failed (${e.runtimeType}).';
            }
            if (!open) return;
            _withText(answer, (t) => _settle(vm, request, ok ? 1 : 0, t));
            if (!wake.isCompleted) wake.complete();
          }());
        }
        if (state != 0) return (state == 1, _result(vm).toDartString());
        // Sleep until an answer arrives, checking the time limit now and then.
        await wake.future.timeout(const Duration(milliseconds: 100), onTimeout: () {});
        if (wake.isCompleted) wake = Completer<void>();
      }
    } finally {
      calloc.free(kind);
      calloc.free(payload);
    }
  }

  commands.listen((message) {
    queue = queue.then((_) async {
      if (message is (SendPort, String, String, String, int)) {
        final (reply, entry, a, b, timeout) = message;
        reply.send(await run(entry, a, b, timeout));
      } else if (message is SendPort) {
        open = false;
        _free(vm);
        fetcher.close();
        commands.close();
        message.send(null);
      }
    });
  });
  ready.send(commands.sendPort);
}
