import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../core/widgets.dart';
import '../data/models.dart';
import '../data/store.dart';
import 'shell.dart';
import 'title.dart';

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key});
  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  var _list = WatchList.watching;

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(libraryProvider).values;
    final rows = all.where((s) => s.list == _list).toList()..sort((a, b) => b.at.compareTo(a.at));
    final text = Theme.of(context).textTheme;
    return AnimatedContainer(
      duration: context.motion(400),
      color: pageColor(context, rows.firstOrNull?.title),
      child: SafeArea(
        bottom: false,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
            child: Text('Library', style: text.headlineMedium),
          ),
          Container(
            height: 52,
            margin: const EdgeInsets.symmetric(horizontal: 20),
            padding: const EdgeInsets.all(4),
            decoration: ShapeDecoration(
                color: context.colors.glass, shape: StadiumBorder(side: BorderSide(color: context.colors.glassEdge))),
            child: Row(children: [
              for (final list in WatchList.values)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: list == _list,
                    child: Material(
                      color: list == _list ? context.colors.fill : Colors.transparent,
                      shape: const StadiumBorder(),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => setState(() => _list = list),
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(list.label,
                                  style: text.titleMedium!.copyWith(
                                      fontSize: 14.5, color: list == _list ? context.colors.onFill : context.colors.ink)),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
          Expanded(
            child: rows.isEmpty
                ? SingleChildScrollView(
                    child: Message(
                      title: switch (_list) {
                        WatchList.watching => 'Nothing in progress',
                        WatchList.planned => 'Nothing planned yet',
                        WatchList.done => 'Nothing finished yet',
                      },
                      body: switch (_list) {
                        WatchList.watching => 'Shows appear here when you start watching.',
                        WatchList.planned => 'Save a show from its page to find it here later.',
                        WatchList.done => 'Shows move here after the last episode.',
                      },
                      action: 'Browse',
                      onAction: () => ref.read(tabProvider.notifier).show(1),
                    ),
                  )
                : LayoutBuilder(builder: (context, size) {
                    final width = (size.maxWidth - 40 - 20) / 3;
                    return GridView.builder(
                      padding: EdgeInsets.fromLTRB(20, 18, 20, menuSpace(context) + 16),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 10,
                        mainAxisSpacing: 18,
                        mainAxisExtent: width * 1.42 + 8 + MediaQuery.textScalerOf(context).scale(13.5) * 2.7,
                      ),
                      itemCount: rows.length,
                      itemBuilder: (_, i) => PosterCard(rows[i].title,
                          width: width, detail: _detail(rows[i]), onTap: () => openTitle(context, ref, rows[i].title)),
                    );
                  }),
          ),
        ]),
      ),
    );
  }

  String _detail(SavedTitle s) {
    final next = upNextFor(s);
    if (s.title.isFilm) return next?.progress == null ? 'Film' : timeLeft(next!.progress!);
    final total = s.title.episodes;
    if (next == null || s.list != WatchList.watching) return total == null ? 'Still airing' : '$total episodes';
    return total == null ? 'Episode ${next.episode}' : 'Episode ${next.episode} of $total';
  }
}
