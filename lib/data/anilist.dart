import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../sources/network.dart';
import 'models.dart';
import 'store.dart';

class LoadError implements Exception {
  const LoadError(this.message);
  final String message;
  @override
  String toString() => message;
}

const _fields = '''
  id title { romaji english } coverImage { extraLarge color } bannerImage averageScore genres
  episodes format seasonYear isAdult nextAiringEpisode { episode airingAt }
''';

MediaTitle titleFromAniList(Map<String, dynamic> m) {
  final names = m['title'] as Map;
  final english = names['english'] as String?;
  final romaji = names['romaji'] as String?;
  final next = m['nextAiringEpisode'] as Map?;
  return MediaTitle(
    origin: 'anilist',
    id: '${m['id']}',
    name: english ?? romaji ?? 'Untitled',
    altName: english == null || english == romaji ? null : romaji,
    cover: (m['coverImage'] as Map?)?['extraLarge'] as String?,
    color: (m['coverImage'] as Map?)?['color'] as String?,
    banner: m['bannerImage'] as String?,
    year: m['seasonYear'] as int?,
    episodes: m['episodes'] as int?,
    genres: ((m['genres'] as List?) ?? const []).cast<String>(),
    score: m['averageScore'] as int?,
    overview: _plain(m['description'] as String?),
    nextEpisode: next?['episode'] as int?,
    nextAiringAt: next == null ? null : DateTime.fromMillisecondsSinceEpoch((next['airingAt'] as int) * 1000),
  );
}

String? _plain(String? html) {
  if (html == null) return null;
  final text = html
      .replaceAll(RegExp(r'<br\s*/?>'), '\n')
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#039;', "'")
      .replaceAll(RegExp(r'\n{2,}'), '\n\n')
      .trim();
  return text.isEmpty ? null : text;
}

class AniList {
  final _client = publicClient();

  Future<Map<String, dynamic>> query(String document, [Map<String, Object?> variables = const {}]) async {
    try {
      final request = await _client.postUrl(Uri.https('graphql.anilist.co', '/'));
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.add(utf8.encode(jsonEncode({'query': document, 'variables': variables})));
      final response = await request.close().timeout(const Duration(seconds: 15));
      final body = await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 15));
      if (response.statusCode == 429) throw const LoadError('AniList is busy. Try again in a minute.');
      if (response.statusCode != 200) throw const LoadError('AniList is not answering right now.');
      return (jsonDecode(body) as Map<String, dynamic>)['data'] as Map<String, dynamic>;
    } on LoadError {
      rethrow;
    } on SocketException {
      throw const LoadError('No internet connection.');
    } on TimeoutException {
      throw const LoadError('AniList took too long to answer.');
    } catch (_) {
      throw const LoadError('AniList is not answering right now.');
    }
  }

  static List<MediaTitle> list(Object? page) => [
        for (final m in ((page as Map?)?['media'] as List? ?? const []).cast<Map<String, dynamic>>())
          if (m['isAdult'] != true) titleFromAniList(m),
      ];
}

final aniListProvider = Provider((ref) => AniList());

class HomeRows {
  const HomeRows({required this.trending, required this.season, required this.today});
  final List<MediaTitle> trending;
  final List<MediaTitle> season;
  final List<({MediaTitle title, int episode, DateTime at})> today;
}

HomeRows homeFromJson(Map<String, dynamic> data) {
  final seen = <int>{};
  return HomeRows(
    trending: AniList.list(data['trending']),
    season: AniList.list(data['season']),
    today: [
      for (final row in ((data['today'] as Map)['airingSchedules'] as List).cast<Map<String, dynamic>>())
        if ((row['media'] as Map)['isAdult'] != true &&
            (row['media'] as Map)['countryOfOrigin'] == 'JP' &&
            seen.add((row['media'] as Map)['id'] as int))
          (
            title: titleFromAniList(row['media'] as Map<String, dynamic>),
            episode: row['episode'] as int,
            at: DateTime.fromMillisecondsSinceEpoch((row['airingAt'] as int) * 1000),
          ),
    ],
  );
}

/// Home shows the last saved rows right away, then the fresh ones.
final homeProvider = StreamProvider<HomeRows>((ref) async* {
  final cache = JsonFile('${ref.watch(dataFolderProvider)}/home.json');
  HomeRows? shown;
  try {
    final saved = await cache.read();
    if (saved != null) yield shown = homeFromJson(saved);
  } catch (_) {}

  final now = DateTime.now();
  final midnight = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch ~/ 1000;
  final season = const ['WINTER', 'SPRING', 'SUMMER', 'FALL'][(now.month - 1) ~/ 3];
  try {
    final data = await ref.read(aniListProvider).query('''
      query(\$season: MediaSeason, \$year: Int, \$from: Int, \$to: Int) {
        trending: Page(perPage: 15) { media(type: ANIME, sort: TRENDING_DESC, isAdult: false) { $_fields } }
        season: Page(perPage: 15) {
          media(type: ANIME, sort: POPULARITY_DESC, season: \$season, seasonYear: \$year, isAdult: false) { $_fields }
        }
        today: Page(perPage: 50) {
          airingSchedules(airingAt_greater: \$from, airingAt_lesser: \$to, sort: TIME) {
            episode airingAt media { $_fields countryOfOrigin }
          }
        }
      }''', {'season': season, 'year': now.year, 'from': midnight, 'to': midnight + 86400});
    final rows = homeFromJson(data);
    unawaited(cache.write(data).catchError((_) {}));
    yield rows;
  } catch (e) {
    if (shown == null) rethrow;
  }
}, retry: (_, _) => null);

final detailsProvider = FutureProvider.autoDispose.family<MediaTitle, String>((ref, id) async {
  final data = await ref.read(aniListProvider).query(
      'query(\$id: Int) { Media(id: \$id, type: ANIME) { $_fields description(asHtml: false) } }',
      {'id': int.parse(id)});
  return titleFromAniList(data['Media'] as Map<String, dynamic>);
}, retry: (_, _) => null);

final searchProvider = FutureProvider.autoDispose.family<List<MediaTitle>, String>((ref, text) async {
  var current = true;
  ref.onDispose(() => current = false);
  // Wait for a pause in typing, so every letter is not a request.
  await Future<void>.delayed(const Duration(milliseconds: 350));
  if (!current) return const [];
  final data = await ref.read(aniListProvider).query('''
    query(\$search: String) {
      Page(perPage: 30) { media(type: ANIME, search: \$search, sort: SEARCH_MATCH, isAdult: false) { $_fields } }
    }''', {'search': text});
  return AniList.list(data['Page']);
}, retry: (_, _) => null);
