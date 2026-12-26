import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../data/models.dart';
import 'theme.dart';

/// Real glass, with live blur. Costly, so only for the menu, round buttons over
/// artwork and the player's panel.
class LiveGlass extends StatelessWidget {
  const LiveGlass({super.key, required this.child, this.radius = BorderRadius.zero, this.color, this.edge = true});
  final Widget child;
  final BorderRadius radius;
  final Color? color;
  final bool edge;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color ?? context.colors.glass,
              borderRadius: radius,
              border: edge ? Border.all(color: context.colors.glassEdge) : null,
            ),
            child: child,
          ),
        ),
      );
}

/// A see-through panel. It sits on soft color, where blur would not show anyway.
class GlassPanel extends StatelessWidget {
  const GlassPanel({super.key, required this.child, this.padding = const EdgeInsets.all(8)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Material(
        color: context.colors.glass,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: context.colors.glassEdge),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      );
}

class RoundButton extends StatelessWidget {
  const RoundButton({super.key, required this.icon, required this.label, required this.onPressed, this.size = 48, this.live = true});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final double size;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final button = SizedBox.square(
      dimension: size,
      child: IconButton(tooltip: label, icon: Icon(icon, size: 22, color: context.colors.ink), onPressed: onPressed),
    );
    return live
        ? LiveGlass(radius: BorderRadius.circular(size), child: button)
        : DecoratedBox(
            decoration: BoxDecoration(
                color: context.colors.glass, shape: BoxShape.circle, border: Border.all(color: context.colors.glassEdge)),
            child: button,
          );
  }
}

class MainButton extends StatelessWidget {
  const MainButton({super.key, required this.label, required this.onPressed, this.icon});
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(54),
          backgroundColor: context.colors.fill,
          foregroundColor: context.colors.onFill,
          textStyle: Theme.of(context).textTheme.labelLarge,
          shape: const StadiumBorder(),
        ),
        onPressed: onPressed,
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (icon != null) ...[Icon(icon, size: 19), const SizedBox(width: 10)],
          Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
        ]),
      );
}

class Artwork extends StatelessWidget {
  const Artwork(this.url, {super.key, this.width, this.height, this.radius = 12, this.alignment = Alignment.center});
  final String? url;
  final double? width;
  final double? height;
  final double radius;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final empty = ColoredBox(
      color: context.colors.glass,
      child: Center(child: Icon(LucideIcons.film, size: 22, color: context.colors.quiet)),
    );
    final scale = MediaQuery.devicePixelRatioOf(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width,
        height: height,
        child: url == null
            ? empty
            : CachedNetworkImage(
                imageUrl: url!,
                fit: BoxFit.cover,
                alignment: alignment,
                memCacheWidth: width == null || !width!.isFinite ? 800 : (width! * scale * 1.3).round(),
                fadeInDuration: context.motion(180),
                placeholder: (_, _) => ColoredBox(color: context.colors.glass),
                errorWidget: (_, _, _) => empty,
              ),
      ),
    );
  }
}

/// Large artwork that melts into the page, with a hint of its color below.
class ArtworkBackdrop extends StatelessWidget {
  const ArtworkBackdrop({super.key, required this.title, required this.height});
  final MediaTitle title;
  final double height;

  @override
  Widget build(BuildContext context) {
    final base = pageColor(context, title);
    return SizedBox(
      height: height,
      child: Stack(fit: StackFit.expand, children: [
        AnimatedSwitcher(
          duration: context.motion(400),
          child: SizedBox.expand(
            key: ValueKey(title.key),
            child: Artwork(title.cover ?? title.banner, radius: 0, alignment: const Alignment(0, -0.6)),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: const [
              0, 0.2, 0.42, 0.7, 1,
            ], colors: [
              const Color(0x80000000),
              Colors.transparent,
              base.withValues(alpha: 0),
              base.withValues(alpha: context.isDark ? 0.8 : 0.88),
              base,
            ]),
          ),
        ),
      ]),
    );
  }
}

/// The page background with the title's tint mixed in.
Color pageColor(BuildContext context, MediaTitle? title) {
  final tint = tintFor(title?.color, context.colors, dark: context.isDark);
  return tint == null ? context.colors.background : Color.lerp(context.colors.background, tint, 0.55)!;
}

/// The big name on artwork. Long names get smaller before they get cut.
class BigName extends StatelessWidget {
  const BigName(this.name, {super.key});
  final String name;
  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        child: Text(name,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            // Already large, and it has to stay on the calm part of the picture.
            textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
            style: Theme.of(context).textTheme.displaySmall!.copyWith(
                fontSize: name.length > 60 ? 25 : name.length > 36 ? 30 : null,
                letterSpacing: name.length > 36 ? -0.7 : null)),
      );
}

class ThinProgress extends StatelessWidget {
  const ThinProgress(this.value, {super.key});
  final double value;
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: LinearProgressIndicator(
          value: value,
          minHeight: 3,
          color: context.colors.ink,
          backgroundColor: context.colors.ink.withValues(alpha: 0.2),
        ),
      );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 28, 20, 12),
        child: Semantics(header: true, child: Text(text, style: Theme.of(context).textTheme.titleLarge)),
      );
}

class PosterCard extends StatelessWidget {
  const PosterCard(this.title, {super.key, required this.onTap, this.detail, this.width = 112});
  final MediaTitle title;
  final String? detail;
  final VoidCallback onTap;
  final double width;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: SizedBox(
            width: width,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Artwork(title.cover, width: width, height: width * 1.42),
              const SizedBox(height: 7),
              Text(title.name,
                  maxLines: detail == null ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium!.copyWith(fontSize: 13.5)),
              if (detail != null)
                Text(detail!, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyMedium!.copyWith(fontSize: 13)),
            ]),
          ),
        ),
      );
}

class PosterRow extends StatelessWidget {
  const PosterRow(this.titles, {super.key, required this.onOpen});
  final List<MediaTitle> titles;
  final void Function(MediaTitle) onOpen;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 112 * 1.42 + 7 + MediaQuery.textScalerOf(context).scale(13.5) * 2.6,
        child: ListView.separated(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          scrollDirection: Axis.horizontal,
          itemCount: titles.length,
          separatorBuilder: (_, _) => const SizedBox(width: 10),
          itemBuilder: (_, i) => PosterCard(titles[i], onTap: () => onOpen(titles[i])),
        ),
      );
}

/// A row inside a panel: picture, two lines, and something at the end.
class PanelRow extends StatelessWidget {
  const PanelRow({
    super.key,
    required this.image,
    required this.name,
    required this.detail,
    required this.onTap,
    this.progress,
    this.trailing = LucideIcons.play,
    this.wide = false,
  });
  final String? image;
  final String name;
  final String detail;
  final double? progress;
  final IconData trailing;
  final bool wide;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(9),
            child: Row(children: [
              Artwork(image, width: wide ? 92 : 46, height: wide ? 56 : 62, radius: 10),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium),
                  Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyMedium),
                  if (progress != null) ...[const SizedBox(height: 6), ThinProgress(progress!)],
                ]),
              ),
              const SizedBox(width: 12),
              Icon(trailing, size: 20, color: context.colors.ink),
              const SizedBox(width: 6),
            ]),
          ),
        ),
      );
}

class Message extends StatelessWidget {
  const Message({super.key, required this.title, required this.body, this.action, this.onAction});
  final String title;
  final String body;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(body, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium!.copyWith(fontSize: 15)),
          if (action != null) ...[
            const SizedBox(height: 20),
            SizedBox(width: 220, child: MainButton(label: action!, onPressed: onAction)),
          ],
        ]),
      );
}

String timeLeft(EpisodeProgress p) {
  final minutes = ((p.duration - p.position).inSeconds / 60).ceil().clamp(1, 100000);
  return minutes < 60
      ? '$minutes min left'
      : minutes % 60 == 0
          ? '${minutes ~/ 60} hr left'
          : '${minutes ~/ 60} hr ${minutes % 60} min left';
}

SystemUiOverlayStyle barStyle(BuildContext context, {required bool lightClock}) =>
    (lightClock ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
      systemNavigationBarIconBrightness: context.isDark ? Brightness.light : Brightness.dark,
    );

/// Keeps the clock readable once a page scrolls under it.
class ClockShade extends StatefulWidget {
  const ClockShade({super.key, required this.color, required this.child});
  final Color color;
  final Widget child;
  @override
  State<ClockShade> createState() => _ClockShadeState();
}

class _ClockShadeState extends State<ClockShade> {
  var _shown = false;

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
        onNotification: (n) {
          final shown = n.metrics.axis == Axis.vertical && n.metrics.pixels > 260;
          if (n.metrics.axis == Axis.vertical && shown != _shown) setState(() => _shown = shown);
          return false;
        },
        child: Stack(children: [
          // Light clock over artwork, then whatever the theme needs.
          AnnotatedRegion<SystemUiOverlayStyle>(
            value: barStyle(context, lightClock: !_shown || context.isDark),
            child: widget.child,
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: MediaQuery.viewPaddingOf(context).top + 14,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _shown ? 1 : 0,
                duration: context.motion(160),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0, 0.7, 1],
                        colors: [widget.color, widget.color.withValues(alpha: 0.94), widget.color.withValues(alpha: 0)]),
                  ),
                ),
              ),
            ),
          ),
        ]),
      );
}

/// Room for the bottom menu.
double menuSpace(BuildContext context) => 84 + MediaQuery.viewPaddingOf(context).bottom;
