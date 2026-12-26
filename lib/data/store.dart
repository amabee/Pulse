import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'models.dart';

/// Reads and writes one JSON file. A save either finishes completely or leaves
/// the previous file as it was, and a damaged file falls back to the last good one.
class JsonFile {
  JsonFile(this.path);
  final String path;
  Future<void> _queue = Future.value();
  Object? _next;
  var _waiting = false;

  Future<Map<String, dynamic>?> read() async {
    for (final file in [File(path), File('$path.bak')]) {
      if (!await file.exists()) continue;
      try {
        return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      } catch (_) {
        // Kept for a closer look, never overwritten in silence.
        await file.copy('${file.path}.damaged');
      }
    }
    return null;
  }

  /// Saves the newest value. Values that arrive during a save replace each other.
  Future<void> write(Object value) {
    _next = value;
    if (_waiting) return _queue;
    _waiting = true;
    return _queue = _queue.catchError((_) {}).then((_) async {
      _waiting = false;
      final text = jsonEncode(_next);
      final temp = File('$path.new');
      await temp.writeAsString(text, flush: true);
      final current = File(path);
      if (await current.exists()) await current.rename('$path.bak');
      await temp.rename(path);
    });
  }
}

/// Folder and saved data, filled in before the app starts.
final dataFolderProvider = Provider<String>((ref) => throw UnimplementedError());
final initialLibraryProvider = Provider<Map<String, SavedTitle>>((ref) => const {});

Map<String, SavedTitle> libraryFromJson(Map<String, dynamic>? json) {
  final out = <String, SavedTitle>{};
  for (final row in ((json?['titles'] as List?) ?? const [])) {
    try {
      final saved = SavedTitle.fromJson(row as Map<String, dynamic>);
      out[saved.title.key] = saved;
    } catch (_) {
      // One bad entry must not cost the rest of the library.
    }
  }
  return out;
}

final libraryProvider = NotifierProvider<LibraryNotifier, Map<String, SavedTitle>>(LibraryNotifier.new);

class LibraryNotifier extends Notifier<Map<String, SavedTitle>> {
  late final JsonFile _file;

  @override
  Map<String, SavedTitle> build() {
    _file = JsonFile('${ref.watch(dataFolderProvider)}/library.json');
    return ref.watch(initialLibraryProvider);
  }

  Future<void> _change(MediaTitle title, SavedTitle Function(SavedTitle) edit) async {
    final current = state[title.key] ?? SavedTitle(title: title, at: DateTime.now());
    state = {...state, title.key: edit(current)};
    try {
      await _file.write({'version': 1, 'titles': [for (final s in state.values) s.toJson()]});
    } catch (e) {
      debugPrint('Saving the library failed: $e');
    }
  }

  Future<void> setList(MediaTitle title, WatchList? list) =>
      _change(title, (s) => s.copyWith(title: title, list: () => list, at: DateTime.now()));

  Future<void> setSource(MediaTitle title, String sourceId, [String? sourceTitle]) => _change(
      title,
      (s) => s.copyWith(
            sourceId: sourceId,
            sourceTitles: sourceTitle == null ? null : {...s.sourceTitles, sourceId: sourceTitle},
          ));

  /// Remembers where someone stopped. An episode counts as watched at 90%.
  Future<void> setProgress(MediaTitle title, String episode, Duration position, Duration duration) =>
      _change(title, (s) {
        if (duration <= Duration.zero || position < const Duration(seconds: 3)) return s;
        final done = position.inMilliseconds >= duration.inMilliseconds * 0.9;
        final progress = {
          ...s.progress,
          episode: EpisodeProgress(position: position, duration: duration, done: done, at: DateTime.now()),
        };
        final last = title.isFilm || (title.episodes != null && episode == '${title.episodes}');
        return s.copyWith(
          title: title,
          progress: progress,
          list: () => done && last ? WatchList.done : (s.list == WatchList.done ? s.list : WatchList.watching),
          at: DateTime.now(),
        );
      });

  Future<void> removeFromContinue(MediaTitle title) =>
      _change(title, (s) => s.copyWith(progress: const {}));
}

/// Something to carry on with: the episode, and where it stopped.
class UpNext {
  const UpNext(this.title, this.episode, this.progress);
  final MediaTitle title;
  final String episode;

  /// Null when the episode has not been started.
  final EpisodeProgress? progress;
}

UpNext? upNextFor(SavedTitle saved) {
  final latest = saved.latest;
  if (latest == null) return null;
  if (!latest.value.done) return UpNext(saved.title, latest.key, latest.value);
  if (saved.title.isFilm) return null;
  final number = int.tryParse(latest.key);
  if (number == null) return null;
  final available = saved.title.available;
  if (available != null && number >= available) return null;
  final next = '${number + 1}';
  final progress = saved.progress[next];
  return progress?.done == true ? null : UpNext(saved.title, next, progress);
}

final continueProvider = Provider<List<UpNext>>((ref) {
  final saved = ref.watch(libraryProvider).values.where((s) => s.progress.isNotEmpty).toList()
    ..sort((a, b) => b.latest!.value.at.compareTo(a.latest!.value.at));
  return [for (final s in saved) ?upNextFor(s)];
});
