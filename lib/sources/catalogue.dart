import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/anilist.dart';
import '../data/store.dart';
import 'engine.dart';
import 'network.dart';

/// The same list Vestra uses on the computer.
final registryUrl = Uri.parse('https://raw.githubusercontent.com/amabee/Foundry/main/extensions/registry.json');

class SourceListing {
  const SourceListing({
    required this.id,
    required this.name,
    required this.version,
    required this.description,
    required this.kinds,
    required this.adult,
    required this.manifestUrl,
    required this.codeUrl,
  });
  final String id;
  final String name;
  final String version;
  final String description;
  final List<String> kinds;
  final bool adult;
  final Uri manifestUrl;
  final Uri codeUrl;
}

final _safeId = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]{0,99}$');
final _host = RegExp(r'^(?!-)[a-z0-9-]{1,63}(?<!-)(\.(?!-)[a-z0-9-]{1,63}(?<!-))+$');
const _knownPermissions = {'network', 'network:session', 'network:cookies'};

/// Keeps the video sources this app can run. Manga and plugins come later.
List<SourceListing> parseListings(Object? json) {
  final out = <SourceListing>[];
  for (final row in json is List ? json : const []) {
    if (row is! Map) continue;
    if (row['type'] != 'onlinestream-provider' && row['type'] != 'custom-source') continue;
    if (row['language'] != 'javascript' || row['brokenTag'] == true) continue;
    final id = row['id'], name = row['name'];
    if (id is! String || !_safeId.hasMatch(id) || name is! String || name.isEmpty) continue;
    final manifest = Uri.tryParse('${row['manifestURI']}'), code = Uri.tryParse('${row['payloadURI']}');
    if (manifest == null || code == null || !manifest.isScheme('https') || !code.isScheme('https')) continue;
    out.add(SourceListing(
      id: id,
      name: name,
      version: '${row['version'] ?? ''}',
      description: '${row['description'] ?? ''}',
      kinds: [for (final k in (row['kinds'] as List?) ?? const []) '$k'],
      adult: row['adult'] == true || name.contains('18+'),
      manifestUrl: manifest,
      codeUrl: code,
    ));
  }
  return out;
}

class Manifest {
  Manifest._(this.json, this.hosts, this.permissions, this.kinds);
  final Map<String, dynamic> json;
  final List<String> hosts;
  final List<String> permissions;
  final List<String> kinds;
  String get id => json['id'] as String;
  String get name => json['name'] as String;
  String get version => '${json['version']}';
  bool get canBrowse => ((json['discovery'] as Map?)?['categories'] as List?)?.contains('popular') ?? false;

  factory Manifest.parse(Object? value) {
    if (value is! Map<String, dynamic>) throw const LoadError('This source is not described correctly.');
    final id = value['id'], name = value['name'];
    final hosts = ((value['hosts'] as List?) ?? const []).map((h) => '$h'.toLowerCase()).toList();
    final permissions = ((value['permissions'] as List?) ?? const []).map((p) => '$p').toList();
    if (id is! String || !_safeId.hasMatch(id) || name is! String || name.isEmpty || hosts.length > 20 ||
        !hosts.every(_host.hasMatch)) {
      throw const LoadError('This source is not described correctly.');
    }
    if (value['role'] != 'stream-source' || !permissions.every(_knownPermissions.contains)) {
      throw const LoadError('This source needs something the phone app cannot do yet.');
    }
    return Manifest._({...value, 'hosts': hosts, 'permissions': permissions}, hosts, permissions,
        ((value['kinds'] as List?) ?? const []).map((k) => '$k').toList());
  }
}

class InstalledSource {
  const InstalledSource(this.manifest, this.sha256);
  final Manifest manifest;
  final String sha256;
  String get id => manifest.id;
  String get name => manifest.name;
}

Future<String> _download(Uri url, int limit) async {
  final client = publicClient();
  try {
    final request = await client.getUrl(url)
      ..followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw const LoadError('The download failed. Try again later.');
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(const Duration(seconds: 20))) {
      bytes.add(chunk);
      if (bytes.length > limit) throw const LoadError('The download is too large.');
    }
    return utf8.decode(bytes.takeBytes());
  } on SocketException {
    throw const LoadError('No internet connection.');
  } on TimeoutException {
    throw const LoadError('The download took too long.');
  } finally {
    client.close(force: true);
  }
}

final listingsProvider = FutureProvider<List<SourceListing>>((ref) async {
  final text = await _download(registryUrl, 2 * 1024 * 1024);
  return parseListings(await compute(jsonDecode, text));
}, retry: (_, _) => null);

final manifestProvider = FutureProvider.autoDispose.family<Manifest, SourceListing>((ref, listing) async {
  final manifest = Manifest.parse(jsonDecode(await _download(listing.manifestUrl, 128 * 1024)));
  if (manifest.id != listing.id) throw const LoadError('This source does not match its listing.');
  return manifest;
}, retry: (_, _) => null);

final initialSourcesProvider = Provider<List<InstalledSource>>((ref) => const []);

List<InstalledSource> sourcesFromJson(Map<String, dynamic>? json) {
  final out = <InstalledSource>[];
  for (final row in (json?['sources'] as List?) ?? const []) {
    try {
      out.add(InstalledSource(Manifest.parse((row as Map)['manifest']), row['sha256'] as String));
    } catch (_) {}
  }
  return out;
}

final sourcesProvider = NotifierProvider<SourcesNotifier, List<InstalledSource>>(SourcesNotifier.new);

class SourcesNotifier extends Notifier<List<InstalledSource>> {
  late final String _folder;
  late final JsonFile _file;

  @override
  List<InstalledSource> build() {
    _folder = ref.watch(dataFolderProvider);
    _file = JsonFile('$_folder/sources.json');
    return ref.watch(initialSourcesProvider);
  }

  Future<void> _save(List<InstalledSource> next) async {
    await _file.write({
      'version': 1,
      'sources': [for (final s in next) {'manifest': s.manifest.json, 'sha256': s.sha256}],
    });
    state = next;
  }

  /// Adds a source with exactly the sites shown to the person who approved it.
  Future<void> add(SourceListing listing, Manifest approved) async {
    final code = await _download(listing.codeUrl, 8 * 1024 * 1024);
    await install(approved, code);
  }

  Future<void> install(Manifest approved, String code) async {
    // Run it once first, so a source that cannot work is never added.
    final trial = await Extension.load(approved.json, code);
    try {
      final methods = await trial.methods();
      if (!const ['search', 'getEpisodes', 'getStreams'].every(methods.contains)) {
        throw const LoadError('This source cannot list or play episodes.');
      }
    } finally {
      await trial.close();
    }
    final file = File('$_folder/sources/${approved.id}.js');
    await file.parent.create(recursive: true);
    await file.writeAsString(code, flush: true);
    await _save([
      ...state.where((s) => s.id != approved.id),
      InstalledSource(approved, sha256.convert(utf8.encode(code)).toString()),
    ]);
    ref.invalidate(runningSourceProvider(approved.id));
  }

  Future<void> remove(String id) async {
    await _save([...state.where((s) => s.id != id)]);
    ref.invalidate(runningSourceProvider(id));
    final file = File('$_folder/sources/$id.js');
    if (await file.exists()) await file.delete();
  }
}

/// Starts a source the first time something asks for it.
final runningSourceProvider = FutureProvider.family<Extension, String>((ref, id) async {
  final source = ref.read(sourcesProvider).where((s) => s.id == id).firstOrNull;
  if (source == null) throw const LoadError('This source was removed.');
  final bytes = await File('${ref.read(dataFolderProvider)}/sources/$id.js').readAsBytes();
  if (sha256.convert(bytes).toString() != source.sha256) {
    throw const LoadError('This source changed on the phone. Remove it and add it again.');
  }
  final extension = await Extension.load(source.manifest.json, utf8.decode(bytes));
  ref.onDispose(extension.close);
  return extension;
}, retry: (_, _) => null);
