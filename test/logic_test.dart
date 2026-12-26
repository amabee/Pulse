import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pulse/core/theme.dart';
import 'package:pulse/data/models.dart';
import 'package:pulse/data/store.dart';
import 'package:pulse/sources/catalogue.dart';
import 'package:pulse/sources/network.dart';
import 'package:pulse/sources/watch.dart';

MediaTitle t(String name, {String id = '1', String? alt, int? year, String kind = 'anime', int? episodes}) =>
    MediaTitle(origin: 'anilist', id: id, name: name, altName: alt, year: year, kind: kind, episodes: episodes);

EpisodeProgress p(int seconds, {bool done = false, int at = 0}) => EpisodeProgress(
    position: Duration(seconds: seconds),
    duration: const Duration(seconds: 1400),
    done: done,
    at: DateTime.fromMillisecondsSinceEpoch(at));

void main() {
  group('matching', () {
    test('ignores accents, case and punctuation', () {
      expect(exactMatches(t('Pokémon: The Movie!'), [t('pokemon the movie')]), hasLength(1));
      expect(exactMatches(t('Frieren', alt: 'Sousou no Frieren'), [t('Sousou no Frieren')]), hasLength(1));
    });
    test('never takes a near match, another season, year or kind', () {
      expect(exactMatches(t('Blue Box'), [t('Blue Box Season 2')]), isEmpty);
      expect(exactMatches(t('Dororo', year: 2019), [t('Dororo', year: 1969)]), isEmpty);
      expect(exactMatches(t('Dororo', year: 2019), [t('Dororo (1969)')]), isEmpty);
      expect(exactMatches(t('Dororo', year: 2019), [t('Dororo (2019)')]), hasLength(1));
      expect(exactMatches(t('Paprika'), [t('Paprika', kind: 'movie')]), isEmpty);
    });
    test('keeps two editions apart, so the person chooses', () {
      expect(exactMatches(t('Naruto'), [t('Naruto', id: 'a'), t('Naruto', id: 'b'), t('Naruto', id: 'b')]), hasLength(2));
    });
  });

  group('what sources send back', () {
    test('drops bad rows and sorts episodes', () {
      final e = parseEpisodes([
        {'id': 'c', 'number': 2},
        {'id': 'a', 'number': 1, 'title': 'One'},
        {'id': 'x', 'number': 'three'},
        {'id': 'dup', 'number': 2},
        {'id': 's', 'number': 1, 'season': 2},
        'junk',
      ]);
      expect(e.map((x) => x.key), ['1', '2', 's2-1']);
      expect(parseEpisodes({'not': 'a list'}), isEmpty);
    });
    test('only https videos, phone sizes first, headers checked', () {
      final s = parseStreams([
        {
          'server': 'A',
          'headers': {'Referer': 'https://a.example/', 'Bad\n': 'x', 'X-Two': 'a\r\nb'},
          'videoSources': [
            {'url': 'http://a.example/v.mp4', 'type': 'mp4', 'quality': '720p'},
            {'url': 'https://a.example/4k.mp4', 'type': 'mp4', 'quality': '2160p'},
            {'url': 'https://a.example/480.mp4', 'type': 'mp4', 'quality': '480p'},
            {'url': 'https://a.example/1080.m3u8', 'type': 'hls', 'quality': '1080p'},
            {'url': 'https://a.example/x.exe', 'type': 'exe', 'quality': '1080p'},
          ],
        },
      ]);
      expect(s.map((x) => x.quality), ['1080p', '480p', '2160p']);
      expect(s.first.headers, {'Referer': 'https://a.example/'});
    });
  });

  group('source list', () {
    Map<String, Object?> row(Map<String, Object?> more) => {
          'id': 'ok', 'name': 'Ok', 'type': 'custom-source', 'language': 'javascript', 'kinds': ['tv'],
          'manifestURI': 'https://x.example/m.json', 'payloadURI': 'https://x.example/i.js', ...more,
        };
    test('keeps usable rows only', () {
      final l = parseListings([
        row({}),
        row({'id': '../../escape'}),
        row({'type': 'manga-provider'}),
        row({'payloadURI': 'http://x.example/i.js'}),
        row({'brokenTag': true}),
        row({'id': 'adult', 'name': 'Thing (18+)'}),
        5,
      ]);
      expect(l.map((x) => x.id), ['ok', 'adult']);
      expect(l.last.adult, isTrue);
    });
    test('refuses unsafe descriptions', () {
      Map<String, dynamic> m(Map<String, Object?> more) =>
          {'id': 'ok', 'name': 'Ok', 'role': 'stream-source', 'permissions': ['network'], 'hosts': ['a.example'], ...more};
      expect(Manifest.parse(m({})).hosts, ['a.example']);
      for (final bad in [
        {'hosts': ['*.example']},
        {'hosts': ['localhost']},
        {'hosts': ['a.example/path']},
        {'permissions': ['library:read']},
        {'role': 'plugin'},
        {'id': 'a/b'},
      ]) {
        expect(() => Manifest.parse(m(bad)), throwsA(anything), reason: '$bad');
      }
    });
  });

  test('addresses at home and on the phone are private', () {
    for (final a in ['127.0.0.1', '10.0.0.4', '192.168.1.1', '172.20.0.1', '169.254.169.254', '100.64.0.1', '0.0.0.0',
      '::1', 'fe80::1', 'fd00::1', '::ffff:10.0.0.1', '64:ff9b::7f00:1']) {
      expect(isPrivateAddress(InternetAddress(a)), isTrue, reason: a);
    }
    for (final a in ['1.1.1.1', '172.32.0.1', '2606:4700::1111', '64:ff9b::101:101']) {
      expect(isPrivateAddress(InternetAddress(a)), isFalse, reason: a);
    }
  });

  group('up next', () {
    SavedTitle s(Map<String, EpisodeProgress> progress, {int? episodes}) =>
        SavedTitle(title: t('X', episodes: episodes), progress: progress, at: DateTime(2026));
    test('resumes, moves on, and stops at the end', () {
      expect(upNextFor(s({}))?.episode, isNull);
      expect(upNextFor(s({'3': p(200)}))?.episode, '3');
      expect(upNextFor(s({'3': p(1390, done: true)}))?.episode, '4');
      expect(upNextFor(s({'12': p(1390, done: true)}, episodes: 12)), isNull);
      expect(upNextFor(s({'1': p(9, at: 1), '7': p(20, at: 9)}))?.episode, '7');
    });
  });

  group('saving', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('pulse'));
    tearDown(() => dir.delete(recursive: true));
    test('many saves at once end with the newest', () async {
      final f = JsonFile('${dir.path}/a.json');
      await Future.wait([for (var i = 0; i < 50; i++) f.write({'n': i})]);
      expect(await JsonFile('${dir.path}/a.json').read(), {'n': 49});
    });
    test('a damaged file falls back to the last good one and is kept', () async {
      final f = JsonFile('${dir.path}/a.json');
      await f.write({'n': 1});
      await f.write({'n': 2});
      await File('${dir.path}/a.json').writeAsString('{"n": ');
      expect(await JsonFile('${dir.path}/a.json').read(), {'n': 1});
      expect(File('${dir.path}/a.json.damaged').existsSync(), isTrue);
    });
    test('titles survive a round trip and one bad row is skipped', () {
      final saved = SavedTitle(
          title: t('X', year: 2020, episodes: 12), list: WatchList.planned, progress: {'2': p(60)}, sourceId: 's',
          sourceTitles: {'s': '9'}, at: DateTime(2026));
      final back = libraryFromJson(jsonDecode(jsonEncode({'titles': [saved.toJson(), {'broken': true}]})) as Map<String, dynamic>);
      expect(back.length, 1);
      expect(jsonEncode(back.values.single.toJson()), jsonEncode(saved.toJson()));
    });
  });

  test('every tint keeps small text readable', () {
    for (final (colors, dark) in [(PulseColors.dark, true), (PulseColors.light, false)]) {
      for (var hue = 0; hue < 360; hue += 10) {
        for (final light in [0.1, 0.5, 0.9]) {
          final c = HSLColor.fromAHSL(1, hue.toDouble(), 1, light).toColor();
          final hex = '#${(c.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';
          final tint = tintFor(hex, colors, dark: dark)!;
          expect(contrast(colors.quiet, tint), greaterThanOrEqualTo(4.5), reason: '$hex $dark');
        }
      }
    }
    expect(tintFor('#777777', PulseColors.dark, dark: true), isNull);
    expect(tintFor('nonsense', PulseColors.dark, dark: true), isNull);
  });
}
