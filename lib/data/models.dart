/// A show or film. `origin` is "anilist", or the id of the source it came from.
class MediaTitle {
  const MediaTitle({
    required this.origin,
    required this.id,
    required this.name,
    this.altName,
    this.cover,
    this.banner,
    this.color,
    this.year,
    this.episodes,
    this.genres = const [],
    this.score,
    this.overview,
    this.kind = 'anime',
    this.nextEpisode,
    this.nextAiringAt,
  });

  final String origin;
  final String id;
  final String name;
  final String? altName;
  final String? cover;
  final String? banner;

  /// The artwork's main color, as `#rrggbb`.
  final String? color;
  final int? year;
  final int? episodes;
  final List<String> genres;
  final int? score;
  final String? overview;
  final String kind;
  final int? nextEpisode;
  final DateTime? nextAiringAt;

  String get key => '$origin/$id';
  bool get fromAniList => origin == 'anilist';
  bool get isFilm => kind == 'movie';

  /// Episodes that can be watched now, when known.
  int? get available => nextEpisode != null ? nextEpisode! - 1 : episodes;

  factory MediaTitle.fromJson(Map<String, dynamic> j) => MediaTitle(
        origin: j['origin'] as String,
        id: j['id'] as String,
        name: j['name'] as String,
        altName: j['altName'] as String?,
        cover: j['cover'] as String?,
        banner: j['banner'] as String?,
        color: j['color'] as String?,
        year: j['year'] as int?,
        episodes: j['episodes'] as int?,
        genres: ((j['genres'] as List?) ?? const []).cast<String>(),
        score: j['score'] as int?,
        overview: j['overview'] as String?,
        kind: j['kind'] as String? ?? 'anime',
        nextEpisode: j['nextEpisode'] as int?,
        nextAiringAt:
            j['nextAiringAt'] == null ? null : DateTime.fromMillisecondsSinceEpoch(j['nextAiringAt'] as int),
      );

  Map<String, dynamic> toJson() => {
        'origin': origin,
        'id': id,
        'name': name,
        'altName': ?altName,
        'cover': ?cover,
        'banner': ?banner,
        'color': ?color,
        'year': ?year,
        'episodes': ?episodes,
        if (genres.isNotEmpty) 'genres': genres,
        'score': ?score,
        'overview': ?overview,
        'kind': kind,
        'nextEpisode': ?nextEpisode,
        'nextAiringAt': ?nextAiringAt?.millisecondsSinceEpoch,
      };
}

enum WatchList {
  watching('Watching'),
  planned('Planned'),
  done('Done');

  const WatchList(this.label);
  final String label;
}

class EpisodeProgress {
  const EpisodeProgress({required this.position, required this.duration, required this.done, required this.at});
  final Duration position;
  final Duration duration;
  final bool done;
  final DateTime at;

  double get fraction => done
      ? 1
      : duration.inMilliseconds == 0
          ? 0
          : (position.inMilliseconds / duration.inMilliseconds).clamp(0, 1).toDouble();

  factory EpisodeProgress.fromJson(Map<String, dynamic> j) => EpisodeProgress(
        position: Duration(milliseconds: j['p'] as int),
        duration: Duration(milliseconds: j['d'] as int),
        done: j['x'] as bool,
        at: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
      );
  Map<String, dynamic> toJson() => {
        'p': position.inMilliseconds,
        'd': duration.inMilliseconds,
        'x': done,
        'at': at.millisecondsSinceEpoch,
      };
}

/// Everything remembered about one title.
class SavedTitle {
  const SavedTitle({
    required this.title,
    this.list,
    this.progress = const {},
    this.sourceId,
    this.sourceTitles = const {},
    required this.at,
  });

  final MediaTitle title;
  final WatchList? list;

  /// Keyed by episode, see [SourceEpisode.key].
  final Map<String, EpisodeProgress> progress;
  final String? sourceId;

  /// The match someone picked by hand, by source.
  final Map<String, String> sourceTitles;
  final DateTime at;

  SavedTitle copyWith({
    MediaTitle? title,
    WatchList? Function()? list,
    Map<String, EpisodeProgress>? progress,
    String? sourceId,
    Map<String, String>? sourceTitles,
    DateTime? at,
  }) =>
      SavedTitle(
        title: title ?? this.title,
        list: list == null ? this.list : list(),
        progress: progress ?? this.progress,
        sourceId: sourceId ?? this.sourceId,
        sourceTitles: sourceTitles ?? this.sourceTitles,
        at: at ?? this.at,
      );

  /// The episode touched last, finished or not.
  MapEntry<String, EpisodeProgress>? get latest {
    MapEntry<String, EpisodeProgress>? best;
    for (final entry in progress.entries) {
      if (best == null || entry.value.at.isAfter(best.value.at)) best = entry;
    }
    return best;
  }

  factory SavedTitle.fromJson(Map<String, dynamic> j) => SavedTitle(
        title: MediaTitle.fromJson(j['title'] as Map<String, dynamic>),
        list: WatchList.values.where((l) => l.name == j['list']).firstOrNull,
        progress: ((j['progress'] as Map?) ?? const {}).map(
            (k, v) => MapEntry(k as String, EpisodeProgress.fromJson(v as Map<String, dynamic>))),
        sourceId: j['source'] as String?,
        sourceTitles: ((j['matches'] as Map?) ?? const {}).cast<String, String>(),
        at: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
      );
  Map<String, dynamic> toJson() => {
        'title': title.toJson(),
        'list': ?list?.name,
        'progress': {for (final e in progress.entries) e.key: e.value.toJson()},
        'source': ?sourceId,
        'matches': sourceTitles,
        'at': at.millisecondsSinceEpoch,
      };
}

class SourceEpisode {
  const SourceEpisode({required this.id, required this.number, this.season, this.title});
  final String id;
  final double number;
  final int? season;
  final String? title;

  /// The same episode on another source gets the same key, so progress follows.
  String get key => season == null || season == 1 ? label : 's$season-$label';
  String get label => number == number.roundToDouble() ? '${number.toInt()}' : '$number';
}

class Subtitle {
  const Subtitle({required this.url, required this.label, required this.isDefault});
  final String url;
  final String label;
  final bool isDefault;
}

class Playable {
  const Playable({
    required this.server,
    required this.url,
    required this.quality,
    required this.type,
    required this.headers,
    required this.subtitles,
  });
  final String server;
  final String url;
  final String quality;
  final String type;
  final Map<String, String> headers;
  final List<Subtitle> subtitles;
}
