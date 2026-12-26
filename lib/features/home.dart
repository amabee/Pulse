import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/theme.dart';
import '../core/widgets.dart';
import '../data/anilist.dart';
import '../data/models.dart';
import '../data/store.dart';
import 'shell.dart';
import 'title.dart';

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final next = ref.watch(continueProvider);
    final home = ref.watch(homeProvider);
    final rows = home.value;
    final hero = next.firstOrNull?.title ?? rows?.trending.firstOrNull;

    if (hero == null) {
      return Center(
        child: home.hasError
            ? Message(
                title: 'Home could not load',
                body: '${home.error}',
                action: 'Try again',
                onAction: () => ref.invalidate(homeProvider))
            : const CircularProgressIndicator(),
      );
    }
    void open(MediaTitle title) => openTitle(context, ref, title);
    final height = MediaQuery.sizeOf(context).height;
    final heroHeight = (height - menuSpace(context) - (next.length > 1 ? 150 : 74)).clamp(420.0, 760.0);
    final clock = TimeOfDay.fromDateTime;

    return AnimatedContainer(
      duration: context.motion(400),
      color: pageColor(context, hero),
      child: ClockShade(color: pageColor(context, hero), child: RefreshIndicator(
        edgeOffset: MediaQuery.viewPaddingOf(context).top,
        onRefresh: () => ref.refresh(homeProvider.future).then((_) {}, onError: (_) {}),
        child: ListView(padding: EdgeInsets.only(bottom: menuSpace(context) + 16), children: [
          Stack(children: [
            ArtworkBackdrop(title: hero, height: heroHeight),
            Positioned(left: 20, right: 20, bottom: 18, child: _Hero(hero, next.firstOrNull)),
            Positioned(
              top: MediaQuery.viewPaddingOf(context).top + 6,
              left: 20,
              right: 10,
              child: Row(children: [
                Expanded(
                    child: Text('Vestra',
                        style: Theme.of(context).textTheme.titleLarge!.copyWith(fontSize: 22, color: Colors.white))),
                IconButton(
                  tooltip: 'Search',
                  onPressed: () => ref.read(tabProvider.notifier).search(),
                  icon: const Icon(LucideIcons.search, color: Colors.white),
                ),
              ]),
            ),
          ]),
          if (next.length > 1)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: GlassPanel(
                child: Column(children: [
                  for (final item in next.skip(1).take(3))
                    PanelRow(
                      wide: true,
                      image: item.title.banner ?? item.title.cover,
                      name: item.title.name,
                      detail: _where(item),
                      progress: item.progress?.fraction,
                      onTap: () => playEpisode(context, ref, item.title, item.episode),
                    ),
                ]),
              ),
            ),
          if (rows != null && rows.today.isNotEmpty) ...[
            const SectionTitle('Out today'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: GlassPanel(
                child: Column(children: [
                  for (final item in _today(rows, ref.watch(libraryProvider)))
                    PanelRow(
                      image: item.title.cover,
                      name: item.title.name,
                      detail: item.at.isBefore(DateTime.now())
                          ? 'Episode ${item.episode}, out now'
                          : 'Episode ${item.episode}, at ${clock(item.at).format(context)}',
                      trailing: LucideIcons.arrowRight,
                      onTap: () => open(item.title),
                    ),
                ]),
              ),
            ),
          ],
          if (rows != null) ...[
            const SectionTitle('Popular this season'),
            PosterRow(rows.season, onOpen: open),
            const SectionTitle('Trending'),
            PosterRow(rows.trending, onOpen: open),
          ],
        ]),
      )),
    );
  }
}

/// Saved shows first, then the ones airing next.
List<({MediaTitle title, int episode, DateTime at})> _today(HomeRows rows, Map<String, SavedTitle> library) {
  final mine = rows.today.where((t) => library[t.title.key]?.list != null);
  final others = rows.today.where((t) => library[t.title.key]?.list == null).toList()
    ..sort((a, b) => (b.title.score ?? 0).compareTo(a.title.score ?? 0));
  return [...mine, ...others].take(4).toList()..sort((a, b) => a.at.compareTo(b.at));
}

String _where(UpNext item) {
  final place = item.title.isFilm ? 'Film' : 'Episode ${item.episode}';
  return item.progress == null ? '$place, up next' : '$place, ${timeLeft(item.progress!)}';
}

class _Hero extends ConsumerWidget {
  const _Hero(this.title, this.next);
  final MediaTitle title;
  final UpNext? next;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final saved = ref.watch(libraryProvider.select((l) => l[title.key]?.list));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      BigName(title.name),
      const SizedBox(height: 10),
      Text(next == null ? title.genres.take(3).join(', ') : _where(next!),
          style: text.bodyLarge!.copyWith(color: context.colors.quiet)),
      const SizedBox(height: 16),
      Row(children: [
        Expanded(
          child: next == null
              ? MainButton(label: 'See episodes', onPressed: () => openTitle(context, ref, title))
              : MainButton(
                  icon: LucideIcons.play,
                  label: title.isFilm
                      ? 'Resume'
                      : '${next!.progress == null ? 'Play' : 'Resume'} episode ${next!.episode}',
                  onPressed: () => playEpisode(context, ref, title, next!.episode)),
        ),
        const SizedBox(width: 10),
        next == null
            ? RoundButton(
                size: 54,
                icon: saved == null ? LucideIcons.bookmark : LucideIcons.check,
                label: saved == null ? 'Add to Planned' : 'Saved in ${saved.label}',
                onPressed: () => chooseList(context, ref, title))
            : RoundButton(
                size: 54, icon: LucideIcons.info, label: 'About this title', onPressed: () => openTitle(context, ref, title)),
      ]),
    ]);
  }
}
