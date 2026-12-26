import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/theme.dart';
import '../core/widgets.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../sources/catalogue.dart';
import '../sources/network.dart';
import '../sources/watch.dart';
import 'title.dart';

class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({super.key, required this.title, required this.sourceId, required this.episode});
  final MediaTitle title;
  final String sourceId;
  final String episode;
  @override
  ConsumerState<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends ConsumerState<PlayerPage> with WidgetsBindingObserver {
  late final LibraryNotifier _library = ref.read(libraryProvider.notifier);
  late String _sourceId = widget.sourceId;
  late String _episode = widget.episode;
  List<SourceEpisode> _episodes = const [];
  List<Playable> _streams = const [];
  int _stream = 0;
  final _failed = <int>{};
  VideoPlayerController? _video;
  Object? _error;
  String _status = 'Finding the episode';

  /// Goes up with every new request, so an old answer is never used.
  int _turn = 0;
  bool _controls = true;
  bool _panel = false;
  bool _fill = false;
  bool _ended = false;
  int? _subtitle;
  double? _drag;
  Timer? _hide;
  Timer? _save;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    WakelockPlus.enable();
    _save = Timer.periodic(const Duration(seconds: 5), (_) => _remember());
    Future.microtask(_start);
  }

  @override
  void dispose() {
    _turn++;
    _remember();
    _hide?.cancel();
    _save?.cancel();
    _video?.removeListener(_changed);
    _video?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _video?.pause();
      _remember();
    }
  }

  void _remember() {
    final value = _video?.value;
    if (value == null || !value.isInitialized || value.hasError) return;
    if (!value.isPlaying && !_ended && _saved == value.position) return;
    _saved = value.position;
    // Just after this moment, because this also runs while the page is closing.
    final (title, episode) = (widget.title, _episode);
    Future(() => _library.setProgress(title, episode, value.position, value.duration));
  }

  Duration? _saved;

  SourceEpisode? get _current => _episodes.where((e) => e.key == _episode).firstOrNull;
  SourceEpisode? get _next {
    final i = _episodes.indexWhere((e) => e.key == _episode);
    return i < 0 || i + 1 >= _episodes.length ? null : _episodes[i + 1];
  }

  Future<void> _closeVideo() async {
    final old = _video;
    _video = null;
    old?.removeListener(_changed);
    await old?.dispose();
  }

  Future<void> _start() async {
    final turn = ++_turn;
    setState(() {
      _error = null;
      _status = 'Finding the episode';
      _streams = const [];
      _failed.clear();
      _ended = false;
      _subtitle = null;
    });
    await _closeVideo();
    try {
      final episodes = await ref
          .read(episodesProvider((titleKey: widget.title.key, sourceId: _sourceId)).future);
      if (turn != _turn) return;
      _episodes = episodes;
      final episode = _current;
      if (episode == null) throw 'This source does not have episode $_episode.';
      setState(() => _status = 'Finding the video');
      final streams = await findStreams(ref, _sourceId, episode.id);
      if (turn != _turn) return;
      _streams = streams;
      unawaited(_library.setSource(widget.title, _sourceId));
      final saved = ref.read(libraryProvider)[widget.title.key]?.progress[_episode];
      await _open(0, saved == null || saved.done ? Duration.zero : saved.position);
    } catch (e) {
      if (turn == _turn && mounted) setState(() => _error = e);
    }
  }

  /// Tries the chosen video, then the others, from the same moment.
  Future<void> _open(int index, Duration at) async {
    final turn = ++_turn;
    await _closeVideo();
    for (var i = index; turn == _turn && mounted;) {
      final stream = _streams[i];
      setState(() {
        _stream = i;
        _error = null;
        _status = _failed.isEmpty ? 'Starting' : 'Trying ${stream.server}, ${stream.quality}';
      });
      final video = VideoPlayerController.networkUrl(Uri.parse(stream.url),
          httpHeaders: stream.headers, formatHint: stream.type == 'hls' ? VideoFormat.hls : null);
      try {
        await video.initialize().timeout(const Duration(seconds: 25));
        if (at > Duration.zero && at < video.value.duration) await video.seekTo(at);
        if (turn != _turn || !mounted) return unawaited(video.dispose());
        video.addListener(_changed);
        setState(() => _video = video);
        await video.play();
        _showControls();
        final preferred = stream.subtitles.indexWhere((s) => s.isDefault);
        if (preferred >= 0) unawaited(_useSubtitle(preferred));
        return;
      } catch (_) {
        unawaited(video.dispose());
        if (turn != _turn) return;
        _failed.add(i);
        final left = [for (var n = 0; n < _streams.length; n++) if (!_failed.contains(n)) n];
        if (left.isEmpty) {
          if (mounted) setState(() => _error = 'None of the videos from this source would play.');
          return;
        }
        i = left.first;
      }
    }
  }

  void _changed() {
    final value = _video?.value;
    if (value == null || !mounted) return;
    if (value.hasError) {
      _failed.add(_stream);
      final left = [for (var n = 0; n < _streams.length; n++) if (!_failed.contains(n)) n];
      if (left.isEmpty) {
        setState(() => _error = 'The video stopped and could not carry on.');
        unawaited(_closeVideo());
      } else {
        unawaited(_open(left.first, value.position));
      }
      return;
    }
    if (value.isCompleted && !_ended) {
      _ended = true;
      _remember();
      if (_next case final next?) {
        _play(next);
        return;
      }
      _controls = true;
    } else if (!value.isCompleted) {
      _ended = false;
    }
    setState(() {});
  }

  void _play(SourceEpisode episode) {
    _remember();
    _episode = episode.key;
    _start();
  }

  Future<void> _useSubtitle(int? index) async {
    final video = _video;
    if (video == null) return;
    setState(() => _subtitle = index);
    if (index == null) return video.setClosedCaptionFile(null);
    final stream = _streams[_stream];
    final track = stream.subtitles[index];
    final client = publicClient();
    try {
      final request = await client.getUrl(Uri.parse(track.url));
      request.followRedirects = false;
      stream.headers.forEach(request.headers.set);
      final response = await request.close().timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) throw 'status ${response.statusCode}';
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > 2 * 1024 * 1024) throw 'too large';
      }
      final text = utf8.decode(bytes, allowMalformed: true).replaceFirst('\ufeff', '');
      if (text.contains('[Script Info]')) throw 'unsupported';
      final ClosedCaptionFile file =
          text.trimLeft().startsWith('WEBVTT') ? WebVTTCaptionFile(text) : SubRipCaptionFile(text);
      if (mounted && _video == video && _subtitle == index) await video.setClosedCaptionFile(Future.value(file));
    } catch (_) {
      if (!mounted || _subtitle != index) return;
      setState(() => _subtitle = null);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('These subtitles could not be loaded.')));
    } finally {
      client.close(force: true);
    }
  }

  void _showControls() {
    if (!mounted) return;
    setState(() => _controls = true);
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 4), () {
      if (mounted && (_video?.value.isPlaying ?? false) && !_panel && _drag == null) setState(() => _controls = false);
    });
  }

  void _skip(int seconds) {
    final value = _video?.value;
    if (value == null) return;
    final to = value.position + Duration(seconds: seconds);
    _video!.seekTo(to < Duration.zero ? Duration.zero : to > value.duration ? value.duration : to);
    _showControls();
  }

  void _toggle() {
    final video = _video;
    if (video == null) return;
    video.value.isPlaying ? video.pause() : video.play();
    _showControls();
  }

  Future<void> _changeSource(String id) async {
    _remember();
    _sourceId = id;
    _panel = false;
    await _start();
  }

  @override
  Widget build(BuildContext context) {
    final video = _video;
    final value = video?.value;
    // The player is always dark, whatever the phone's theme.
    return Theme(
      data: pulseTheme(Brightness.dark),
      child: Builder(
        builder: (context) => PopScope(
          canPop: !_panel,
          onPopInvokedWithResult: (popped, _) {
            if (!popped) setState(() => _panel = false);
          },
          child: Scaffold(
            backgroundColor: Colors.black,
            body: Stack(fit: StackFit.expand, children: [
              if (video != null)
                FittedBox(
                  fit: _fill ? BoxFit.cover : BoxFit.contain,
                  clipBehavior: Clip.hardEdge,
                  child: SizedBox(width: value!.size.width, height: value.size.height, child: VideoPlayer(video)),
                ),
              if (value != null && value.caption.text.isNotEmpty) _captions(context, value.caption.text),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: () => _panel
                    ? setState(() => _panel = false)
                    : _controls
                        ? setState(() => _controls = false)
                        : _showControls(),
                onDoubleTapDown: (d) =>
                    _skip(d.localPosition.dx < MediaQuery.sizeOf(context).width / 2 ? -10 : 10),
                onDoubleTap: () {},
              ),
              if (_error != null)
                _problem(context)
              else if (video == null)
                _loading(context)
              else ...[
                if (value!.isBuffering && !_controls) const Center(child: CircularProgressIndicator()),
                IgnorePointer(
                  ignoring: !_controls || _panel,
                  child: AnimatedOpacity(
                    opacity: _controls && !_panel ? 1 : 0,
                    duration: context.motion(180),
                    child: _overlay(context, value),
                  ),
                ),
              ],
              if (_panel) _sidePanel(context),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _captions(BuildContext context, String text) => Positioned(
        left: 40,
        right: 40,
        bottom: _controls ? 104 : 26,
        child: Text(
          text.replaceAll(RegExp(r'<[^>]*>|\{\\[^}]*\}'), ''),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge!.copyWith(
            fontSize: 21,
            color: Colors.white,
            shadows: const [Shadow(blurRadius: 4), Shadow(blurRadius: 10), Shadow(offset: Offset(0, 1), blurRadius: 2)],
          ),
        ),
      );

  String get _place => widget.title.isFilm ? '' : 'Episode ${_current?.label ?? _episode}';

  Widget _topBar(BuildContext context, {bool tools = true}) => Row(children: [
        IconButton(
            tooltip: 'Back', icon: const Icon(LucideIcons.arrowLeft), onPressed: () => Navigator.of(context).pop()),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(widget.title.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium!.copyWith(fontSize: 17)),
            if (_place.isNotEmpty) Text(_place, style: Theme.of(context).textTheme.bodyMedium),
          ]),
        ),
        if (tools) ...[
          IconButton(
              tooltip: _fill ? 'Show the whole picture' : 'Fill the screen',
              icon: Icon(_fill ? LucideIcons.minimize : LucideIcons.maximize),
              onPressed: () {
                setState(() => _fill = !_fill);
                _showControls();
              }),
          IconButton(
              tooltip: 'Source, quality and subtitles',
              icon: const Icon(LucideIcons.slidersHorizontal),
              onPressed: () => setState(() => _panel = true)),
        ],
      ]);

  Widget _loading(BuildContext context) => SafeArea(
        child: Stack(children: [
          Padding(padding: const EdgeInsets.all(12), child: _topBar(context, tools: false)),
          Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 18),
              Semantics(liveRegion: true, child: Text(_status, style: Theme.of(context).textTheme.titleMedium)),
            ]),
          ),
        ]),
      );

  Widget _problem(BuildContext context) => SafeArea(
        child: Stack(children: [
          Padding(padding: const EdgeInsets.all(12), child: _topBar(context, tools: false)),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text('This did not play', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text('$_error', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 20),
                Row(children: [
                  Expanded(child: MainButton(label: 'Try again', onPressed: _start)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(54),
                          foregroundColor: context.colors.ink,
                          side: BorderSide(color: context.colors.glassEdge)),
                      onPressed: () => setState(() => _panel = true),
                      child: const Text('Change source'),
                    ),
                  ),
                ]),
              ]),
            ),
          ),
        ]),
      );

  Widget _overlay(BuildContext context, VideoPlayerValue value) {
    final total = value.duration.inMilliseconds.toDouble();
    final at = (_drag ?? value.position.inMilliseconds.toDouble()).clamp(0.0, total);
    final next = _next;
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: [0, 0.3, 0.6, 1],
            colors: [Color(0xb3000000), Color(0x40000000), Color(0x40000000), Color(0xcc000000)]),
      ),
      child: SafeArea(
        minimum: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Stack(children: [
          Align(alignment: Alignment.topCenter, child: _topBar(context)),
          Center(
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                  iconSize: 34,
                  padding: const EdgeInsets.all(14),
                  tooltip: 'Back 10 seconds',
                  icon: const Icon(Icons.replay_10_rounded),
                  onPressed: () => _skip(-10)),
              const SizedBox(width: 44),
              SizedBox.square(
                dimension: 72,
                child: value.isBuffering
                    ? const Padding(padding: EdgeInsets.all(18), child: CircularProgressIndicator())
                    : IconButton.filled(
                        style: IconButton.styleFrom(
                            backgroundColor: context.colors.fill, foregroundColor: context.colors.onFill),
                        iconSize: 32,
                        tooltip: value.isPlaying ? 'Pause' : 'Play',
                        icon: Icon(value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                        onPressed: _toggle),
              ),
              const SizedBox(width: 44),
              IconButton(
                  iconSize: 34,
                  padding: const EdgeInsets.all(14),
                  tooltip: 'Forward 10 seconds',
                  icon: const Icon(Icons.forward_10_rounded),
                  onPressed: () => _skip(10)),
            ]),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(children: [
                  Text(_clock(Duration(milliseconds: at.round())), style: text.titleMedium),
                  Text(' of ${_clock(value.duration)}', style: text.bodyMedium!.copyWith(fontSize: 15)),
                  const Spacer(),
                  if (next != null)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                          foregroundColor: context.colors.ink,
                          minimumSize: const Size(48, 48),
                          textStyle: text.titleMedium),
                      iconAlignment: IconAlignment.end,
                      onPressed: () => _play(next),
                      icon: const Icon(LucideIcons.skipForward, size: 19),
                      label: Text('Episode ${next.label}'),
                    ),
                ]),
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 4,
                  activeTrackColor: context.colors.ink,
                  inactiveTrackColor: Colors.white30,
                  thumbColor: context.colors.ink,
                  overlayColor: Colors.white24,
                  secondaryActiveTrackColor: Colors.white54,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                ),
                child: Slider(
                  max: total <= 0 ? 1 : total,
                  value: at,
                  secondaryTrackValue: value.buffered.isEmpty
                      ? null
                      : value.buffered.last.end.inMilliseconds.toDouble().clamp(0.0, total),
                  semanticFormatterCallback: (v) => _clock(Duration(milliseconds: v.round())),
                  onChanged: (v) => setState(() => _drag = v),
                  onChangeEnd: (v) async {
                    await _video?.seekTo(Duration(milliseconds: v.round()));
                    if (mounted) setState(() => _drag = null);
                    _showControls();
                  },
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _sidePanel(BuildContext context) {
    final sources = sourcesFor(widget.title, ref.watch(sourcesProvider));
    final subtitles = _streams.isEmpty ? const <Subtitle>[] : _streams[_stream].subtitles;
    final text = Theme.of(context).textTheme;
    Widget row(String label, bool selected, VoidCallback onTap) => ListTile(
          dense: true,
          minTileHeight: 48,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          selected: selected,
          selectedTileColor: context.colors.ink.withValues(alpha: 0.12),
          title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleMedium),
          trailing: selected ? Icon(LucideIcons.check, size: 19, color: context.colors.ink) : null,
          onTap: onTap,
        );
    Widget heading(String label) =>
        Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 6), child: Text(label, style: text.titleLarge));

    return SafeArea(
      minimum: const EdgeInsets.all(12),
      child: Align(
        alignment: Alignment.centerRight,
        child: LiveGlass(
          radius: BorderRadius.circular(24),
          color: const Color(0xb3141a18),
          child: Material(
            type: MaterialType.transparency,
            child: SizedBox(
              width: 340,
              height: double.infinity,
              child: ListView(padding: const EdgeInsets.all(8), children: [
                Row(children: [
                  Expanded(child: heading('Source')),
                  IconButton(
                      tooltip: 'Close', icon: const Icon(LucideIcons.x), onPressed: () => setState(() => _panel = false)),
                ]),
                for (final s in sources) row(s.name, s.id == _sourceId, () => _changeSource(s.id)),
                if (_streams.length > 1) ...[
                  heading('Quality'),
                  for (final (i, s) in _streams.indexed)
                    row('${s.quality}, ${s.server}', i == _stream, () {
                      final at = _video?.value.position ?? Duration.zero;
                      _failed.clear();
                      setState(() => _panel = false);
                      _open(i, at);
                    }),
                ],
                if (subtitles.isNotEmpty) ...[
                  heading('Subtitles'),
                  row('Off', _subtitle == null, () => _useSubtitle(null)),
                  for (final (i, s) in subtitles.indexed) row(s.label, i == _subtitle, () => _useSubtitle(i)),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

String _clock(Duration d) {
  final seconds = (d.inSeconds % 60).toString().padLeft(2, '0');
  final minutes = d.inMinutes % 60;
  return d.inHours > 0 ? '${d.inHours}:${minutes.toString().padLeft(2, '0')}:$seconds' : '$minutes:$seconds';
}
