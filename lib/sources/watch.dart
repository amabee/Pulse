import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/anilist.dart';
import '../data/models.dart';
import '../data/store.dart';
import 'catalogue.dart';

/// Everything a source sends back is checked here. Bad rows are left out.
String? _https(Object? value) =>
    value is String && value.length <= 2048 && (Uri.tryParse(value)?.isScheme('https') ?? false) ? value : null;

String? _text(Object? value, int max) =>
    value is String && value.trim().isNotEmpty && value.length <= max ? value.trim() : null;

Iterable<Map> _rows(Object? raw, int cap) => raw is List ? raw.take(cap).whereType<Map>() : const [];

List<MediaTitle> parseTitles(Object? raw, String sourceId, String fallbackKind) => [
      for (final row in _rows(raw, 50))
        if (_text(row['id'], 500) != null && _text(row['title'], 500) != null)
          MediaTitle(
            origin: sourceId,
            id: _text(row['id'], 500)!,
            name: _text(row['title'], 500)!,
            kind: const {'anime', 'movie', 'tv', 'kdrama'}.contains(row['kind']) ? row['kind'] as String : fallbackKind,
            year: row['year'] is int ? row['year'] as int : null,
            cover: _https(row['cover']),
            banner: _https(row['backdrop']),
            overview: _text(row['overview'], 4000),
          ),
    ];

List<SourceEpisode> parseEpisodes(Object? raw) {
  final seen = <String>{};
  final out = [
    for (final row in _rows(raw, 5000))
      if (_text(row['id'], 500) != null &&
          row['number'] is num &&
          (row['number'] as num) >= 0 &&
          (row['number'] as num) <= 10000)
        SourceEpisode(
          id: row['id'] as String,
          number: (row['number'] as num).toDouble(),
          season: row['season'] is int ? row['season'] as int : null,
          title: _text(row['title'], 500),
        ),
  ]..sort((a, b) {
      final season = (a.season ?? 1).compareTo(b.season ?? 1);
      return season != 0 ? season : a.number.compareTo(b.number);
    });
  return out.where((e) => seen.add(e.key)).toList();
}

Map<String, String> _headers(Object? raw) => raw is! Map || raw.length > 16
    ? const {}
    : {
        for (final e in raw.entries)
          if (e.key is String &&
              e.value is String &&
              RegExp(r'^[A-Za-z0-9-]{1,100}$').hasMatch(e.key as String) &&
              (e.value as String).length <= 1024 &&
              !(e.value as String).contains(RegExp(r'[\r\n\x00]')))
            e.key as String: e.value as String,
      };

int _height(String quality) => int.tryParse(RegExp(r'(\d{3,4})p?').firstMatch(quality)?.group(1) ?? '') ?? 720;

/// Every way to play an episode, best for a phone first: up to 1080p, larger ones last.
List<Playable> parseStreams(Object? raw) {
  final out = <Playable>[];
  for (final server in _rows(raw, 25)) {
    final name = _text(server['server'], 120);
    if (name == null) continue;
    final group = <Playable>[
      for (final video in _rows(server['videoSources'], 50))
        if (_https(video['url']) != null && const {'hls', 'mp4', 'mkv'}.contains(video['type']))
          Playable(
            server: name,
            url: video['url'] as String,
            quality: _text(video['quality'], 60) ?? 'Auto',
            type: video['type'] as String,
            headers: {..._headers(server['headers']), ..._headers(video['headers'])},
            subtitles: [
              for (final s in _rows(video['subtitles'], 50))
                if (_https(s['url']) != null)
                  Subtitle(
                    url: s['url'] as String,
                    label: _text(s['title'], 200) ?? _text(s['language'], 100) ?? 'Subtitles',
                    isDefault: s['isDefault'] == true,
                  ),
            ],
          ),
    ];
    int rank(Playable p) {
      final h = _height(p.quality);
      return h > 1080 ? -h : h;
    }

    out.addAll(group..sort((a, b) => rank(b).compareTo(rank(a))));
  }
  return out;
}

const _marks = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ā': 'a', 'ç': 'c', 'è': 'e', 'é': 'e', 'ê': 'e',
  'ë': 'e', 'ē': 'e', 'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ī': 'i', 'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o',
  'õ': 'o', 'ö': 'o', 'ō': 'o', 'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ū': 'u', 'ý': 'y', 'ÿ': 'y',
};

String normaliseTitle(String value) => value
    .toLowerCase()
    .split('')
    .map((c) => _marks[c] ?? c)
    .join()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();

({String name, int? year, bool clash}) _identity(String title, int? year) {
  final suffix = RegExp(r'\s+\((\d{4})\)\s*$').firstMatch(title);
  final own = suffix == null ? null : int.parse(suffix.group(1)!);
  return (
    name: normaliseTitle(suffix == null ? title : title.substring(0, suffix.start)),
    year: year ?? own,
    clash: year != null && own != null && year != own,
  );
}

/// Only an exact name counts, and years must agree. Playing the wrong show is
/// worse than asking which one is right.
List<MediaTitle> exactMatches(MediaTitle wanted, List<MediaTitle> found) {
  final names = {
    for (final n in [wanted.name, ?wanted.altName]) _identity(n, wanted.year).name,
  }..remove('');
  final target = _identity(wanted.name, wanted.year);
  final ids = <String>{};
  return [
    for (final f in found)
      if (_identity(f.name, f.year) case (:final name, :final year, clash: false)
          when names.contains(name) &&
              f.kind == wanted.kind &&
              (year == null || target.year == null || year == target.year) &&
              ids.add(f.id))
        f,
  ];
}

typedef EpisodeRequest = ({String titleKey, String sourceId});

/// Raised when a source has no certain match, so the person can choose.
class NeedsChoice implements Exception {
  const NeedsChoice(this.sourceName);
  final String sourceName;
  @override
  String toString() => '$sourceName has no exact match for this title.';
}

Future<List<MediaTitle>> searchSource(Ref ref, String sourceId, String text, String kind) async {
  final extension = await ref.read(runningSourceProvider(sourceId).future);
  return parseTitles(
      await extension.call('search', [text, {'limit': 10, 'kind': kind}]), sourceId, kind);
}

final sourceSearchProvider =
    FutureProvider.autoDispose.family<List<MediaTitle>, ({String sourceId, String text, String kind})>((ref, q) async {
  var current = true;
  ref.onDispose(() => current = false);
  await Future<void>.delayed(const Duration(milliseconds: 350));
  return current ? searchSource(ref, q.sourceId, q.text, q.kind) : const [];
}, retry: (_, _) => null);

/// Titles currently open, so a source can be asked about them by key.
final openTitlesProvider = Provider<Map<String, MediaTitle>>((ref) => {});

final episodesProvider = FutureProvider.autoDispose.family<List<SourceEpisode>, EpisodeRequest>((ref, request) async {
  final title = ref.read(openTitlesProvider)[request.titleKey] ?? ref.read(libraryProvider)[request.titleKey]!.title;
  final chosen = ref.watch(libraryProvider.select((l) => l[request.titleKey]?.sourceTitles[request.sourceId]));
  final source = ref.watch(sourcesProvider).where((s) => s.id == request.sourceId).firstOrNull;
  if (source == null) throw const LoadError('This source was removed.');
  final extension = await ref.watch(runningSourceProvider(request.sourceId).future);

  var id = title.origin == request.sourceId ? title.id : chosen;
  if (id == null) {
    for (final name in {title.name, ?title.altName}) {
      final found = exactMatches(title, await searchSource(ref, request.sourceId, name, title.kind));
      if (found.length > 1) throw NeedsChoice(source.name);
      if (found.isNotEmpty) {
        id = found.single.id;
        break;
      }
    }
  }
  if (id == null) throw NeedsChoice(source.name);
  final episodes = parseEpisodes(await extension.call('getEpisodes', [id]));
  if (episodes.isEmpty) throw LoadError('${source.name} has no episodes for this title yet.');
  ref.keepAlive();
  return episodes;
}, retry: (_, _) => null);

Future<List<Playable>> findStreams(WidgetRef ref, String sourceId, String episodeId) async {
  final extension = await ref.read(runningSourceProvider(sourceId).future);
  final streams = parseStreams(await extension.call('getStreams', [episodeId]));
  if (streams.isEmpty) throw const LoadError('This source has no video for this episode.');
  return streams;
}

/// What a source features, for Browse. Only sources that offer it.
final featuredProvider = FutureProvider.autoDispose.family<List<MediaTitle>, String>((ref, sourceId) async {
  final source = ref.watch(sourcesProvider).where((s) => s.id == sourceId).firstOrNull;
  if (source == null || !source.manifest.canBrowse) return const [];
  final extension = await ref.watch(runningSourceProvider(sourceId).future);
  final kinds = source.manifest.kinds;
  final page = await extension.call('browse', ['popular', {'page': 1, 'limit': 14, 'kind': kinds.firstOrNull}]);
  ref.keepAlive();
  return parseTitles(page is Map ? page['items'] : null, sourceId, kinds.firstOrNull ?? 'movie');
}, retry: (_, _) => null);
