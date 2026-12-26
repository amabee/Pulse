import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/theme.dart';
import '../core/widgets.dart';
import '../data/anilist.dart';
import '../sources/catalogue.dart';

class SourcesPage extends ConsumerStatefulWidget {
  const SourcesPage({super.key});
  @override
  ConsumerState<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends ConsumerState<SourcesPage> {
  var _adult = false;

  @override
  Widget build(BuildContext context) {
    final added = ref.watch(sourcesProvider);
    final listings = ref.watch(listingsProvider);
    final text = Theme.of(context).textTheme;
    final available = [
      for (final l in listings.value ?? const <SourceListing>[])
        if (!added.any((s) => s.id == l.id) && (_adult || !l.adult)) l,
    ];
    return SafeArea(
      bottom: false,
      child: ListView(padding: EdgeInsets.only(bottom: menuSpace(context) + 16), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
          child: Text('Sources', style: text.headlineMedium),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text('Sources find the videos. You choose which ones Vestra may use.',
              style: text.bodyLarge!.copyWith(color: context.colors.quiet)),
        ),
        if (added.isNotEmpty) ...[
          const SectionTitle('Added'),
          for (final s in added)
            _Row(
              name: s.name,
              detail: _kinds(s.manifest.kinds),
              action: IconButton(
                  tooltip: 'Remove ${s.name}', icon: const Icon(LucideIcons.trash2, size: 20), onPressed: () => _remove(s)),
            ),
        ],
        const SectionTitle('Available'),
        ...switch (listings) {
          AsyncError(:final error) => [
              Message(
                  title: 'The list could not load',
                  body: '$error',
                  action: 'Try again',
                  onAction: () => ref.invalidate(listingsProvider)),
            ],
          AsyncData() => [
              for (final l in available)
                _Row(
                  name: l.name,
                  detail: _kinds(l.kinds),
                  onTap: () => _review(l),
                  action: TextButton(
                    style: TextButton.styleFrom(
                        foregroundColor: context.colors.ink, textStyle: text.titleMedium, minimumSize: const Size(64, 48)),
                    onPressed: () => _review(l),
                    child: const Text('Add'),
                  ),
                ),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                title: Text('Show 18+ sources', style: text.titleMedium),
                value: _adult,
                activeThumbColor: context.colors.onFill,
                activeTrackColor: context.colors.fill,
                onChanged: (v) => setState(() => _adult = v),
              ),
            ],
          _ => const [Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))],
        },
      ]),
    );
  }

  String _kinds(List<String> kinds) => kinds
      .map((k) => switch (k) { 'anime' => 'Anime', 'movie' => 'Films', 'tv' => 'TV shows', 'kdrama' => 'K-drama', _ => k })
      .join(', ');

  void _review(SourceListing listing) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => _ReviewSheet(listing),
      );

  Future<void> _remove(InstalledSource source) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Remove ${source.name}?'),
        content: const Text('Your lists and progress stay. You can add it again anytime.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Remove')),
        ],
      ),
    );
    if (sure ?? false) await ref.read(sourcesProvider.notifier).remove(source.id);
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.name, required this.detail, required this.action, this.onTap});
  final String name;
  final String detail;
  final Widget action;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: const EdgeInsets.fromLTRB(20, 0, 12, 0),
        title: Text(name, style: Theme.of(context).textTheme.titleMedium),
        subtitle: Text(detail, style: Theme.of(context).textTheme.bodyMedium),
        trailing: action,
        onTap: onTap,
      );
}

/// Shows exactly what a source may do before it is added.
class _ReviewSheet extends ConsumerStatefulWidget {
  const _ReviewSheet(this.listing);
  final SourceListing listing;
  @override
  ConsumerState<_ReviewSheet> createState() => _ReviewSheetState();
}

class _ReviewSheetState extends ConsumerState<_ReviewSheet> {
  var _busy = false;
  String? _error;

  Future<void> _add(Manifest manifest) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sourcesProvider.notifier).add(widget.listing, manifest);
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${manifest.name} added')));
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e is LoadError ? e.message : 'This source could not be added.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final manifest = ref.watch(manifestProvider(widget.listing));
    final text = Theme.of(context).textTheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Text(widget.listing.name, style: text.headlineMedium!.copyWith(fontSize: 25)),
              const SizedBox(height: 8),
              Text(widget.listing.description, style: text.bodyLarge!.copyWith(color: context.colors.quiet)),
              const SizedBox(height: 20),
              ...switch (manifest) {
                AsyncData(:final value) => [
                    Text('What it can do', style: text.titleLarge),
                    const SizedBox(height: 8),
                    Text(
                      value.hosts.isEmpty || !value.permissions.contains('network')
                          ? 'It lists videos only. It cannot contact any site itself.'
                          : 'It can contact these sites and nothing else:\n${value.hosts.join('\n')}',
                      style: text.bodyLarge,
                    ),
                    if (value.permissions.contains('network:cookies') || value.permissions.contains('network:session'))
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text('It can keep its own session with those sites. It never sees your accounts.',
                            style: text.bodyLarge),
                      ),
                    const SizedBox(height: 22),
                    if (_error != null)
                      Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Semantics(liveRegion: true, child: Text(_error!, style: text.titleMedium))),
                    MainButton(label: _busy ? 'Adding' : 'Add source', onPressed: _busy ? null : () => _add(value)),
                  ],
                AsyncError(:final error) => [
                    Text(error is LoadError ? error.message : 'This source could not be read.', style: text.titleMedium),
                    const SizedBox(height: 16),
                    MainButton(label: 'Try again', onPressed: () => ref.invalidate(manifestProvider(widget.listing))),
                  ],
                _ => const [Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))],
              },
            ]),
          ),
        ),
      ),
    );
  }
}
