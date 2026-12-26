import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/theme.dart';
import '../core/widgets.dart';
import 'browse.dart';
import 'home.dart';
import 'library.dart';
import 'sources.dart';

final tabProvider = NotifierProvider<TabNotifier, int>(TabNotifier.new);

final searchFocusProvider = Provider<FocusNode>((ref) {
  final node = FocusNode();
  ref.onDispose(node.dispose);
  return node;
});

class TabNotifier extends Notifier<int> {
  @override
  int build() => 0;
  void show(int tab) {
    FocusManager.instance.primaryFocus?.unfocus(); // closes the keyboard
    state = tab;
  }

  /// Opens Browse ready to type.
  void search() {
    show(1);
    WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(searchFocusProvider).requestFocus());
  }
}

const _tabs = [
  (LucideIcons.house, 'Home'),
  (LucideIcons.compass, 'Browse'),
  (LucideIcons.library, 'Library'),
  (LucideIcons.plug, 'Sources'),
];

class Shell extends ConsumerStatefulWidget {
  const Shell({super.key});
  @override
  ConsumerState<Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<Shell> {
  final _opened = {0};

  @override
  Widget build(BuildContext context) {
    final tab = ref.watch(tabProvider);
    _opened.add(tab);
    final colors = context.colors;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: barStyle(context, lightClock: context.isDark),
      child: PopScope(
        canPop: tab == 0,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) ref.read(tabProvider.notifier).show(0);
        },
        child: Scaffold(
          extendBody: true,
          body: IndexedStack(index: tab, children: [
            for (final (i, page) in const [HomePage(), BrowsePage(), LibraryPage(), SourcesPage()].indexed)
              _opened.contains(i) ? page : const SizedBox(),
          ]),
          bottomNavigationBar: LiveGlass(
            color: colors.bar,
            edge: false,
            child: DecoratedBox(
              decoration: BoxDecoration(border: Border(top: BorderSide(color: colors.glassEdge))),
              child: SafeArea(
                top: false,
                child: Row(children: [
                  for (final (i, (icon, label)) in _tabs.indexed)
                    Expanded(
                      child: Semantics(
                        selected: i == tab,
                        button: true,
                        child: InkResponse(
                          onTap: () => ref.read(tabProvider.notifier).show(i),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Column(mainAxisSize: MainAxisSize.min, children: [
                              AnimatedContainer(
                                duration: context.motion(200),
                                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 5),
                                decoration: ShapeDecoration(
                                    shape: const StadiumBorder(),
                                    color: colors.ink.withValues(alpha: i == tab ? 0.12 : 0)),
                                child: Icon(icon, size: 22, color: i == tab ? colors.ink : colors.quiet),
                              ),
                              const SizedBox(height: 4),
                              Text(label,
                                  maxLines: 1,
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelSmall!
                                      .copyWith(color: i == tab ? colors.ink : colors.quiet)),
                            ]),
                          ),
                        ),
                      ),
                    ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
