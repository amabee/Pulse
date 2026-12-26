// Runs on a phone. It uses a throwaway folder and a stand-in source, and plays
// Caminandes, a free film by the Blender Foundation.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pulse/data/models.dart';
import 'package:pulse/data/store.dart';
import 'package:pulse/features/player.dart';
import 'package:pulse/features/shell.dart';
import 'package:pulse/features/title.dart';
import 'package:pulse/main.dart';
import 'package:pulse/sources/catalogue.dart';
import 'package:pulse/sources/engine.dart';
import 'package:video_player/video_player.dart';

const _film = 'https://archive.org/download/Caminandes1LlamaDrama/01_llama_drama_1080p.mp4';
const _code = '''
export function activate() {
  return {
    async search(q) {
      return [{ id: "right", title: "Sousou no Frieren TV", year: 2023, kind: "anime" },
              { id: "wrong", title: "Something else", kind: "anime" }];
    },
    async getEpisodes(id) {
      if (id !== "right") throw new Error("wrong title " + id);
      return Array.from({ length: 28 }, (_, i) => ({ id: "e" + (i + 1), number: i + 1 }));
    },
    async getStreams(id) {
      return [
        { server: "Dead", videoSources: [{ url: "https://archive.org/download/none-such-item-pulse/x.mp4", type: "mp4", quality: "1080p" }] },
        { server: "Alive", videoSources: [{ url: "$_film", type: "mp4", quality: "720p" }] },
      ];
    },
  };
}''';

Manifest manifest({List<String> permissions = const [], List<String> hosts = const []}) => Manifest.parse({
      'id': 'stand-in', 'name': 'Stand-in', 'version': '1', 'role': 'stream-source', 'kinds': ['anime'],
      'permissions': permissions, 'hosts': hosts,
    });

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<String> failure(String body, {int ms = 1500}) async {
    final e = await Extension.load(manifest(permissions: ['network'], hosts: ['example.com']).json,
        'export function activate({ host }) { return { async run() { $body } }; }');
    try {
      return 'NOT STOPPED ${await e.call('run', [], timeout: Duration(milliseconds: ms))}';
    } catch (e) {
      return '$e'.toLowerCase();
    } finally {
      await e.close();
    }
  }

  testWidgets('a source cannot run away or reach other places', (tester) async {
    await tester.runAsync(() async {
      expect(await failure('while (true) {}'), contains('interrupted'));
      expect(await failure('await new Promise(() => {})'), contains('too long'));
      expect(await failure('const a = []; while (true) a.push(new Uint8Array(1e6));', ms: 5000), contains('memory'));
      expect(await failure('return host.fetch({ url: "https://example.org/" })'), contains('not one of the hosts'));
      expect(await failure('return host.fetch({ url: "http://example.com/" })'), contains('only https'));
      expect(await failure('return (await host.fetch({ url: "https://example.com/" })).status', ms: 15000),
          'not stopped 200'.toUpperCase());
    });
  });

  testWidgets('pick a match, skip a dead video, carry on, and remember', (tester) async {
    final dir = await Directory.systemTemp.createTemp('pulse_test');
    Future<void> until(bool Function() done, String what, [int seconds = 40]) async {
      final end = DateTime.now().add(Duration(seconds: seconds));
      while (!done()) {
        if (DateTime.now().isAfter(end)) fail('Waited too long for: $what');
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Finder has(String text) => find.textContaining(text);
    bool seen(Finder f) => f.evaluate().isNotEmpty;

    await tester.pumpWidget(await buildApp(dir.path));
    await until(() => seen(find.byType(Shell)), 'the app');
    final context = tester.element(find.byType(Shell));
    final box = ProviderScope.containerOf(context);
    await box.read(sourcesProvider.notifier).install(manifest(), _code);

    const title = MediaTitle(origin: 'anilist', id: '154587', name: 'Frieren: Beyond Journey’s End', episodes: 28);
    box.read(tabProvider);
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TitlePage(title)));

    await until(() => seen(has('Pick the right one')), 'the no-match message');
    await tester.tap(has('Pick the right one'));
    await until(() => seen(find.text('Sousou no Frieren TV')), 'search results');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Sousou no Frieren TV'));
    await until(() => seen(find.text('25 to 28')), 'episodes in groups');
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(has('Play episode 1'));
    VideoPlayerController? video() {
      final f = find.byType(VideoPlayer);
      return seen(f) ? tester.widget<VideoPlayer>(f).controller : null;
    }

    await until(() => (video()?.value.position ?? Duration.zero) > const Duration(seconds: 1), 'the second video', 60);
    expect(video()!.dataSource, _film);

    final first = video()!;
    await first.seekTo(first.value.duration - const Duration(seconds: 2));
    await until(() => video() != null && video() != first && video()!.value.position > const Duration(seconds: 1),
        'episode 2 to start by itself', 60);
    expect(seen(find.byType(PlayerPage)), isTrue);
    await video()!.seekTo(const Duration(seconds: 40));
    await until(() => video()!.value.position > const Duration(seconds: 41), 'the jump');

    Navigator.of(tester.element(find.byType(PlayerPage))).pop();
    await until(() => seen(has('Resume episode 2')), 'the title page to offer episode 2');

    await tester.pump(const Duration(seconds: 1));
    final disk = libraryFromJson(await JsonFile('${dir.path}/library.json').read());
    final saved = disk['anilist/154587']!;
    expect(saved.progress['1']!.done, isTrue);
    expect(saved.progress['2']!.position.inSeconds, inInclusiveRange(40, 55));
    expect(saved.list, WatchList.watching);
    expect(saved.sourceTitles, {'stand-in': 'right'});

    // Code changed on disk must not run.
    await File('${dir.path}/sources/stand-in.js').writeAsString('$_code ');
    box.invalidate(runningSourceProvider('stand-in'));
    await expectLater(box.read(runningSourceProvider('stand-in').future), throwsA(predicate((e) => '$e'.contains('changed'))));
    await box.read(sourcesProvider.notifier).remove('stand-in');
    expect(File('${dir.path}/sources/stand-in.js').existsSync(), isFalse);
  });
}
