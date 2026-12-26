import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/theme.dart';
import '../core/widgets.dart';
import '../data/anilist.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../sources/catalogue.dart';
import '../sources/watch.dart';
import 'player.dart';
import 'shell.dart';

Route<T> _fade<T>(BuildContext context, Widget page) => PageRouteBuilder(
      transitionDuration: context.motion(300),
      reverseTransitionDuration: context.motion(220),
      pageBuilder: (_, _, _) => page,
      transitionsBuilder: (_, animation, _, child) {
        final eased = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: eased,
          child: SlideTransition(
              position: Tween(begin: const Offset(0, 0.03), end: Offset.zero).animate(eased), child: child),
        );
      },
    );

void openTitle(BuildContext context, WidgetRef ref, MediaTitle title) {
  ref.read(openTitlesProvider)[title.key] = title;
  Navigator.of(context).push(_fade(context, TitlePage(title)));
}

/// Sources that can play this title.
List<InstalledSource> sourcesFor(MediaTitle title, List<InstalledSource> sources) => title.fromAniList
    ? sources.where((s) => s.manifest.kinds.contains(title.kind)).toList()
    : sources.where((s) => s.id == title.origin).toList();

String? currentSource(MediaTitle title, SavedTitle? saved, List<InstalledSource> sources) {
  final usable = sourcesFor(title, sources);
  return (usable.where((s) => s.id == saved?.sourceId).firstOrNull ?? usable.firstOrNull)?.id;
}

/// Plays right away when the source is known, else opens the title.
Future<void> playEpisode(BuildContext context, WidgetRef ref, MediaTitle title, String episode) async {
  ref.read(openTitlesProvider)[title.key] = title;
  final source = currentSource(title, ref.read(libraryProvider)[title.key], ref.read(sourcesProvider));
  if (source == null) return openTitle(context, ref, title);
  await Navigator.of(context).push(_fade<void>(context, PlayerPage(title: title, sourceId: source, episode: episode)));
}

Future<void> chooseList(BuildContext context, WidgetRef ref, MediaTitle title) => showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => Consumer(builder: (_, ref, _) {
        final current = ref.watch(libraryProvider.select((l) => l[title.key]?.list));
        return SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final list in WatchList.values)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                title: Text(list.label, style: Theme.of(context).textTheme.titleMedium),
                trailing: current == list ? const Icon(LucideIcons.check) : null,
                onTap: () {
                  ref.read(libraryProvider.notifier).setList(title, list);
                  Navigator.pop(sheet);
                },
              ),
            if (current != null)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                title: Text('Remove from Library', style: Theme.of(context).textTheme.titleMedium),
                onTap: () {
                  ref.read(libraryProvider.notifier).setList(title, null);
                  Navigator.pop(sheet);
                },
              ),
            const SizedBox(height: 8),
          ]),
        );
      }),
    );

class TitlePage extends ConsumerStatefulWidget {
  const TitlePage(this.title, {super.key});
  final MediaTitle title;
  @override
  ConsumerState<TitlePage> createState() => _TitlePageState();
}

class _TitlePageState extends ConsumerState<TitlePage> {
  int? _group;

  @override
  Widget build(BuildContext context) {
    final details = widget.title.fromAniList ? ref.watch(detailsProvider(widget.title.id)) : null;
    final title = details?.value ?? widget.title;
    ref.read(openTitlesProvider)[title.key] = title;
    final saved = ref.watch(libraryProvider.select((l) => l[title.key]));
    final sources = ref.watch(sourcesProvider);
    final sourceId = currentSource(title, saved, sources);
    final episodes = sourceId == null
        ? null
        : ref.watch(episodesProvider((titleKey: title.key, sourceId: sourceId)));
    final text = Theme.of(context).textTheme;
    final next = saved == null ? null : upNextFor(saved);
    final facts = [
      if (title.genres.isNotEmpty) title.genres.take(2).join(', '),
      if (title.year != null) '${title.year}',
      if (title.score != null) '${title.score}% on AniList',
    ].join('. ').replaceAllMapped(RegExp(r'(\d{4})\. (\d+%)'), (m) => '${m[1]}, ${m[2]}');

    void play(String episode) {
      if (sourceId == null) {
        _needSource(context, ref);
      } else {
        playEpisode(context, ref, title, episode);
      }
    }

    final top = MediaQuery.viewPaddingOf(context).top;
    return Scaffold(
      backgroundColor: pageColor(context, title),
      body: Stack(children: [
        ClockShade(color: pageColor(context, title), child: ListView(padding: EdgeInsets.only(bottom: MediaQuery.viewPaddingOf(context).bottom + 28), children: [
          Stack(children: [
            ArtworkBackdrop(title: title, height: 500),
            Positioned(
              left: 20,
              right: 20,
              bottom: 14,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                BigName(title.name),
                if (facts.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 9),
                    child: Text(facts, style: text.bodyLarge!.copyWith(color: context.colors.quiet, fontSize: 15)),
                  ),
                const SizedBox(height: 16),
                Row(children: [
                  Expanded(
                    child: MainButton(
                      icon: LucideIcons.play,
                      label: title.isFilm
                          ? (next?.progress == null ? 'Play' : 'Resume')
                          : '${next?.progress == null ? 'Play' : 'Resume'} episode ${next?.episode ?? episodes?.value?.firstOrNull?.label ?? 1}',
                      onPressed: () => play(next?.episode ?? episodes?.value?.firstOrNull?.key ?? '1'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  RoundButton(
                    size: 54,
                    live: false,
                    icon: saved?.list == null ? LucideIcons.bookmark : LucideIcons.check,
                    label: saved?.list == null ? 'Save to a list' : 'Saved in ${saved!.list!.label}',
                    onPressed: () => chooseList(context, ref, title),
                  ),
                ]),
              ]),
            ),
          ]),
          if (!title.isFilm || sourceId == null || episodes is AsyncError)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
              child: GlassPanel(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    const SizedBox(width: 4),
                    Expanded(
                      flex: 2,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(title.isFilm ? 'Source' : 'Episodes', style: text.titleLarge),
                      ),
                    ),
                    Flexible(
                      flex: 3,
                      child: TextButton(
                      style: TextButton.styleFrom(
                          foregroundColor: context.colors.ink,
                          textStyle: text.titleMedium!.copyWith(fontSize: 14.5),
                          minimumSize: const Size(48, 48)),
                      onPressed: () => sourceId == null ? _needSource(context, ref) : _pickSource(context, title, sourceId),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Flexible(
                          child: Text(
                              sourceId == null ? 'Choose source' : sources.firstWhere((s) => s.id == sourceId).name,
                              overflow: TextOverflow.ellipsis),
                        ),
                        const SizedBox(width: 4),
                        const Icon(LucideIcons.chevronDown, size: 17),
                      ]),
                    )),
                  ]),
                  const SizedBox(height: 4),
                  if (episodes is AsyncError)
                    _EpisodeProblem(
                      error: episodes!.error!,
                      onChoose: () => _pickMatch(context, title, sourceId!),
                      onRetry: () => ref.invalidate(episodesProvider((titleKey: title.key, sourceId: sourceId!))),
                      onOther: () => _pickSource(context, title, sourceId!),
                    )
                  else if (!title.isFilm)
                    _tiles(context, title, saved, episodes, play),
                ]),
              ),
            ),
          if (title.overview != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 26, 20, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('About', style: text.titleLarge),
                const SizedBox(height: 8),
                Text(title.overview!, style: text.bodyLarge!.copyWith(color: context.colors.quiet)),
              ]),
            ),
        ])),
        Positioned(
          top: top + 6,
          left: 14,
          child: RoundButton(icon: LucideIcons.arrowLeft, label: 'Back', onPressed: () => Navigator.maybePop(context)),
        ),
      ]),
    );
  }

  /// Shows what AniList knows straight away, then what the source really has.
  Widget _tiles(BuildContext context, MediaTitle title, SavedTitle? saved, AsyncValue<List<SourceEpisode>>? found,
      void Function(String) play) {
    final fromSource = found?.value;
    final known = title.available ?? 0;
    final rows = fromSource ??
        [for (var i = 1; i <= known; i++) SourceEpisode(id: '', number: i.toDouble())];
    if (rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: found?.isLoading ?? false
            ? const Center(child: CircularProgressIndicator())
            : Text('No episodes are out yet.', style: Theme.of(context).textTheme.bodyMedium),
      );
    }
    const size = 24;
    final groups = (rows.length / size).ceil();
    final current = rows.indexWhere((e) => e.key == (saved == null ? null : upNextFor(saved)?.episode));
    final group = (_group ?? (current < 0 ? 0 : current ~/ size)).clamp(0, groups - 1);
    final shown = rows.skip(group * size).take(size).toList();
    final textSize = MediaQuery.textScalerOf(context).scale(12);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (groups > 1)
        SizedBox(
          height: 48,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (var g = 0; g < groups; g++)
              Padding(
                padding: const EdgeInsets.only(right: 6, bottom: 6),
                child: _Pill(
                  '${rows[g * size].label} to ${rows[((g + 1) * size - 1).clamp(0, rows.length - 1)].label}',
                  selected: g == group,
                  onTap: () => setState(() => _group = g),
                ),
              ),
          ]),
        ),
      GridView.builder(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: textSize > 15 ? 3 : 4,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          mainAxisExtent: 44 + textSize * 1.9,
        ),
        itemCount: shown.length,
        itemBuilder: (_, i) => _EpisodeTile(shown[i],
            progress: saved?.progress[shown[i].key], current: group * size + i == current, onTap: () => play(shown[i].key)),
      ),
    ]);
  }

  void _pickMatch(BuildContext context, MediaTitle title, String sourceId) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => _MatchSheet(title: title, sourceId: sourceId),
      );

  void _pickSource(BuildContext context, MediaTitle title, String current) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (sheet) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
            child: ListView(shrinkWrap: true, children: [
              for (final source in sourcesFor(title, ref.read(sourcesProvider)))
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  title: Text(source.name, style: Theme.of(context).textTheme.titleMedium),
                  trailing: source.id == current ? const Icon(LucideIcons.check) : null,
                  onTap: () {
                    ref.read(libraryProvider.notifier).setSource(title, source.id);
                    Navigator.pop(sheet);
                  },
                ),
              if (title.fromAniList)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  leading: const Icon(LucideIcons.search, size: 20),
                  title: Text('Wrong show? Pick the right one', style: Theme.of(context).textTheme.titleMedium),
                  onTap: () {
                    Navigator.pop(sheet);
                    _pickMatch(context, title, current);
                  },
                ),
            ]),
          ),
        ),
      );
}

void _needSource(BuildContext context, WidgetRef ref) => showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Message(
          title: 'Add a source to watch',
          body: 'Vestra finds episodes through sources you choose. Add one, then come back to this title.',
          action: 'See sources',
          onAction: () {
            ref.read(tabProvider.notifier).show(3);
            Navigator.of(context).popUntil((r) => r.isFirst);
          },
        ),
      ),
    );

class _Pill extends StatelessWidget {
  const _Pill(this.label, {required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected ? context.colors.fill : context.colors.glass,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Center(
                child: Text(label,
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium!
                        .copyWith(fontSize: 14, color: selected ? context.colors.onFill : context.colors.ink)),
              ),
            ),
          ),
        ),
      );
}

class _EpisodeTile extends StatelessWidget {
  const _EpisodeTile(this.episode, {required this.progress, required this.current, required this.onTap});
  final SourceEpisode episode;
  final EpisodeProgress? progress;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final done = progress?.done ?? false;
    final ink = current ? colors.onFill : done ? colors.quiet : colors.ink;
    final note = done
        ? 'Watched'
        : progress != null
            ? timeLeft(progress!)
            : episode.season != null && episode.season! > 1
                ? 'Season ${episode.season}'
                : 'Play';
    return Semantics(
      button: true,
      label: 'Episode ${episode.label}${episode.title == null ? '' : ', ${episode.title}'}, $note',
      excludeSemantics: true,
      child: Material(
        color: current ? colors.fill : colors.ink.withValues(alpha: done ? 0.05 : 0.1),
        borderRadius: BorderRadius.circular(15),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(11, 8, 6, 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(episode.label,
                    style: Theme.of(context).textTheme.titleLarge!.copyWith(color: ink, fontSize: 19, height: 1)),
                Text(note,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall!.copyWith(color: ink)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EpisodeProblem extends StatelessWidget {
  const _EpisodeProblem({required this.error, required this.onChoose, required this.onRetry, required this.onOther});
  final Object error;
  final VoidCallback onChoose;
  final VoidCallback onRetry;
  final VoidCallback onOther;

  @override
  Widget build(BuildContext context) {
    final choice = error is NeedsChoice;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('$error', style: Theme.of(context).textTheme.bodyLarge),
        const SizedBox(height: 14),
        MainButton(label: choice ? 'Pick the right one' : 'Try again', onPressed: choice ? onChoose : onRetry),
        const SizedBox(height: 4),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: context.colors.ink, minimumSize: const Size.fromHeight(48)),
          onPressed: onOther,
          child: const Text('Use another source'),
        ),
      ]),
    );
  }
}

class _MatchSheet extends ConsumerStatefulWidget {
  const _MatchSheet({required this.title, required this.sourceId});
  final MediaTitle title;
  final String sourceId;
  @override
  ConsumerState<_MatchSheet> createState() => _MatchSheetState();
}

class _MatchSheetState extends ConsumerState<_MatchSheet> {
  late final _text = TextEditingController(text: widget.title.name);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _text.text.trim();
    final found = query.isEmpty
        ? null
        : ref.watch(sourceSearchProvider((sourceId: widget.sourceId, text: query, kind: widget.title.kind)));
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: SearchField(controller: _text, hint: 'Search this source', onChanged: () => setState(() {})),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: switch (found) {
              null => const SizedBox(),
              AsyncData(:final value) when value.isEmpty =>
                const Message(title: 'Nothing found', body: 'Try a shorter name, or its Japanese title.'),
              AsyncData(:final value) => ListView(padding: const EdgeInsets.symmetric(horizontal: 12), children: [
                  for (final t in value)
                    PanelRow(
                      image: t.cover,
                      name: t.name,
                      detail: t.year == null ? 'Year not given' : '${t.year}',
                      trailing: LucideIcons.check,
                      onTap: () {
                        ref.read(libraryProvider.notifier).setSource(widget.title, widget.sourceId, t.id);
                        Navigator.pop(context);
                      },
                    ),
                ]),
              AsyncError(:final error) => Message(title: 'The search failed', body: '$error'),
              _ => const Center(child: CircularProgressIndicator()),
            },
          ),
        ]),
      ),
    );
  }
}

class SearchField extends StatelessWidget {
  const SearchField({super.key, required this.controller, required this.hint, required this.onChanged, this.focusNode});
  final FocusNode? focusNode;
  final TextEditingController controller;
  final String hint;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        focusNode: focusNode,
        onChanged: (_) => onChanged(),
        textInputAction: TextInputAction.search,
        style: Theme.of(context).textTheme.bodyLarge,
        cursorColor: context.colors.ink,
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: Theme.of(context).textTheme.bodyLarge!.copyWith(color: context.colors.quiet),
          filled: true,
          fillColor: context.colors.glass,
          prefixIcon: Icon(LucideIcons.search, size: 20, color: context.colors.quiet),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear',
                  icon: Icon(LucideIcons.x, size: 19, color: context.colors.quiet),
                  onPressed: () {
                    controller.clear();
                    onChanged();
                  }),
          contentPadding: const EdgeInsets.symmetric(vertical: 15),
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(28), borderSide: BorderSide(color: context.colors.glassEdge)),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(28), borderSide: BorderSide(color: context.colors.glassEdge)),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(28), borderSide: BorderSide(color: context.colors.quiet)),
        ),
      );
}
