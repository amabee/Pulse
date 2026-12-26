import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../core/widgets.dart';
import '../data/anilist.dart';
import '../data/models.dart';
import '../sources/catalogue.dart';
import '../sources/watch.dart';
import 'shell.dart';
import 'title.dart';

class BrowsePage extends ConsumerStatefulWidget {
  const BrowsePage({super.key});
  @override
  ConsumerState<BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends ConsumerState<BrowsePage> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _open(MediaTitle title) {
    FocusManager.instance.primaryFocus?.unfocus(); // so the keyboard stays closed on return
    openTitle(context, ref, title);
  }

  @override
  Widget build(BuildContext context) {
    final query = _text.text.trim();
    return SafeArea(
      bottom: false,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
          child: SearchField(
              controller: _text,
              focusNode: ref.watch(searchFocusProvider),
              hint: 'Search anime',
              onChanged: () => setState(() {})),
        ),
        Expanded(child: query.isEmpty ? _browse(context) : _results(context, query)),
      ]),
    );
  }

  Widget _browse(BuildContext context) {
    final home = ref.watch(homeProvider);
    // Films and shows that live only on a source, such as NASA+.
    final featured = [
      for (final s in ref.watch(sourcesProvider))
        if (s.manifest.canBrowse && !s.manifest.kinds.contains('anime')) (s, ref.watch(featuredProvider(s.id)).value ?? const []),
    ];
    if (home.value == null && featured.every((f) => f.$2.isEmpty)) {
      return Center(
        child: home.hasError
            ? Message(
                title: 'Browse could not load',
                body: '${home.error}',
                action: 'Try again',
                onAction: () => ref.invalidate(homeProvider))
            : const CircularProgressIndicator(),
      );
    }
    return ListView(padding: EdgeInsets.only(bottom: menuSpace(context) + 16), children: [
      if (home.value case final rows?) ...[
        const SectionTitle('Trending'),
        PosterRow(rows.trending, onOpen: _open),
        const SectionTitle('Popular this season'),
        PosterRow(rows.season, onOpen: _open),
      ],
      for (final (source, titles) in featured)
        if (titles.isNotEmpty) ...[
          SectionTitle('From ${source.name}'),
          PosterRow(titles, onOpen: _open),
        ],
    ]);
  }

  Widget _results(BuildContext context, String query) {
    final found = ref.watch(searchProvider(query));
    return switch (found) {
      AsyncData(:final value) when value.isEmpty =>
        const SingleChildScrollView(child: Message(title: 'Nothing found', body: 'Check the spelling, or try a shorter name.')),
      AsyncData(:final value) => LayoutBuilder(builder: (context, size) {
          final width = (size.maxWidth - 40 - 20) / 3;
          return GridView.builder(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.fromLTRB(20, 16, 20, menuSpace(context) + 16),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: 10,
              mainAxisSpacing: 18,
              mainAxisExtent: width * 1.42 + 8 + MediaQuery.textScalerOf(context).scale(13.5) * 2.7,
            ),
            itemCount: value.length,
            itemBuilder: (_, i) => PosterCard(value[i],
                width: width, detail: value[i].year == null ? 'Not dated' : '${value[i].year}', onTap: () => _open(value[i])),
          );
        }),
      AsyncError(:final error) => SingleChildScrollView(
          child: Message(
              title: 'Search did not work',
              body: '$error',
              action: 'Try again',
              onAction: () => ref.invalidate(searchProvider(query)))),
      _ => Center(child: CircularProgressIndicator(color: context.colors.ink)),
    };
  }
}
