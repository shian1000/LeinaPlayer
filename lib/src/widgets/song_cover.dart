import 'dart:math';

import 'package:flutter/material.dart';

import '../data/album_covers.dart';
import '../data/startup_covers.dart';
import '../theme.dart';
import '../theme_controller.dart';
import 'cover_art.dart';
import 'cover_filters.dart';

/// Covers this big and up use the large image (the full player).
bool isLargeCover(double size) => size >= 120;

/// What [SongCover] draws for [image] at [size]: decoded at the size shown, with the user's
/// filter ([seed] varies its grain). Also used to get a cover ready before it's shown
/// ([precacheSongCover]), so both must build equal providers.
ImageProvider coverImageFor(
  BuildContext context,
  ImageProvider image,
  double size,
  String seed, {
  double? strength,
}) {
  final ratio = MediaQuery.devicePixelRatioOf(context);
  final pixels = (size * ratio).round();
  final themes = ThemeScope.maybeOf(context);
  final filter = themes?.coverFilter ?? CoverFilter.none;
  final mix = strength ?? themes?.coverFilterStrength ?? 1;
  if (filter == CoverFilter.none || mix <= 0) {
    // By height, so a 16:9 thumbnail, cropped to the middle square, stays sharp.
    return ResizeImage(image, height: pixels);
  }
  return FilteredImage(
    image,
    filter: filter,
    size: pixels,
    color: themes?.monochromeColor ?? ThemeController.defaultMonochromeColor,
    // About 1.25 dp per dot: coarse enough to see, fine enough to read.
    dot: max(2, (ratio * 1.25).round()),
    seed: seed.hashCode,
    strength: mix,
    background: themes?.monochromeBackground,
  );
}

/// Finds and decodes [cover] at [size] (filter included) ahead of time, so a screen that opens
/// later shows it in its first frame.
Future<void> precacheSongCover(
  BuildContext context,
  CoverRequest cover,
  double size,
) async {
  final covers = AlbumCoversScope.maybeOf(context);
  if (covers == null) return;
  final image = await covers.resolve(cover, large: isLargeCover(size));
  if (image == null || !context.mounted) return;
  await precacheImage(coverImageFor(context, image, size, cover.seed), context);
}

/// The [SongCover]s under a [CoverWaitsScope] whose cover isn't drawn yet, nor known to be
/// missing: a picture standing in for them all (Home's card remembered from the last start)
/// goes once there are none.
class CoverWaits extends ChangeNotifier {
  final _waiting = <Object>{};

  bool get done => _waiting.isEmpty;

  void _set(Object cover, bool waiting) {
    if (waiting ? _waiting.add(cover) : _waiting.remove(cover)) {
      notifyListeners();
    }
  }
}

/// Gives the [SongCover]s below it [waits]. They report as they build, so a listener must not
/// rebuild at once (after the frame).
class CoverWaitsScope extends InheritedWidget {
  const CoverWaitsScope({super.key, required this.waits, required super.child});

  final CoverWaits waits;

  static CoverWaits? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<CoverWaitsScope>()?.waits;

  @override
  bool updateShouldNotify(CoverWaitsScope old) => waits != old.waits;
}

/// A song's album cover ([AlbumCovers]); the placeholder [CoverArt] until it's found, or when
/// no source has one.
class SongCover extends StatefulWidget {
  const SongCover({
    super.key,
    required this.cover,
    this.size = 56,
    this.filterStrength,
    this.startup,
  });

  final CoverRequest cover;
  final double size;

  /// Instead of the filter's saved intensity (the slider's preview).
  final double? filterStrength;

  /// A place seen as the app starts (Home's first cards, the mini player), and the song it
  /// shows: the cover found there is remembered ([StartupCovers]), and on the next start it
  /// stands in until this one is found again. Until [settled] (Home's songs before music.db
  /// has loaded, looked for without their album) what's found here is neither shown over the
  /// stand-in nor remembered: it may be another picture than the song's own cover.
  final ({String slot, String check, bool settled})? startup;

  @override
  State<SongCover> createState() => _SongCoverState();
}

class _SongCoverState extends State<SongCover> {
  ImageProvider? _image;
  Object? _request;

  /// A frame of this song's cover has been drawn: when the image changes (a rebuild with
  /// another filter or size), the old one stays until the new one is ready, not the placeholder.
  bool _shown = false;

  /// Looked for and not found, or its picture failed: the placeholder is all there is.
  bool _missing = false;

  /// The placeholder has been on screen: the cover found after it fades in over it.
  bool _placeholderShown = false;

  /// The cover is fading in: not done yet for [CoverWaits] (a picture taken now would catch
  /// it half-way).
  bool _fading = false;

  /// Duration of the cover fading in over the placeholder.
  static const fadeIn = Duration(milliseconds: 500);

  CoverWaits? _waits;

  void _report() => _waits?._set(this, (!_shown && !_missing) || _fading);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final waits = CoverWaitsScope.maybeOf(context);
    if (waits != _waits) {
      _waits?._set(this, false);
      _waits = waits;
    }
    // Also when the cover sources change or the cache is cleared (the scope notifies).
    _resolve();
  }

  @override
  void didUpdateWidget(SongCover old) {
    super.didUpdateWidget(old);
    if (old.cover.identity != widget.cover.identity) {
      _image = null;
      _shown = false;
      _missing = false;
      _placeholderShown = false;
      _fading = false;
      _resolve();
    } else if (isLargeCover(old.size) != isLargeCover(widget.size) ||
        // The same cover, now with the song a video may be searched for (the player's song
        // shown before music.db loaded, QueueSession.showSaved), and nothing found without it.
        (_image == null &&
            old.cover.videoSearch == null &&
            widget.cover.videoSearch != null)) {
      _resolve();
    } else if (old.startup?.settled == false &&
        widget.startup?.settled == true) {
      // Found while it couldn't be told apart from another picture: the same request now.
      if (_image case final image?) _remember(image, widget.cover.seed);
    }
  }

  @override
  void dispose() {
    _waits?._set(this, false);
    _request = null;
    super.dispose();
  }

  void _resolve() {
    final covers = AlbumCoversScope.maybeOf(context);
    if (covers == null) return;
    final large = isLargeCover(widget.size);
    // Known from before: shown in this very frame; still checked again below.
    _image = covers.known(widget.cover, large: large) ?? _image;
    final request = Object();
    _request = request;
    bool wanted() => mounted && _request == request;
    final cover = widget.cover;
    final asked = widget.startup;
    _report();
    covers
        .resolve(cover, large: large, wanted: wanted)
        .then((image) {
          // Settled meanwhile (music.db loaded while this was looked for): the same request.
          final startup = wanted() ? widget.startup : asked;
          if (image != null && startup != null && startup.settled) {
            _rememberIn(covers, startup, image, cover.seed);
          }
          if (!wanted()) return;
          if (image != _image) setState(() => _image = image);
          if (image == null && _image == null) {
            _missing = true;
            _report();
          }
        })
        .catchError((Object e) {
          debugPrint('Showing a cover failed: $e');
          if (!mounted || _request != request) return;
          _missing = true;
          _report();
        });
  }

  void _remember(ImageProvider image, String seed) {
    final covers = AlbumCoversScope.maybeOf(context);
    final startup = widget.startup;
    if (covers != null && startup != null) {
      _rememberIn(covers, startup, image, seed);
    }
  }

  static void _rememberIn(
    AlbumCovers covers,
    ({String slot, String check, bool settled}) startup,
    ImageProvider image,
    String seed,
  ) {
    covers.startup
        ?.remember(startup.slot, startup.check, image, seed)
        .catchError(
          (Object e) => debugPrint('Remembering a start-up cover failed: $e'),
        );
  }

  /// What stands in for the cover until it's found, from the last start.
  StartupCover? _standIn(BuildContext context) => switch (widget.startup) {
    (:final slot, :final check, settled: _) => AlbumCoversScope.maybeOf(
      context,
    )?.startup?.of(slot, check),
    null => null,
  };

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final placeholder = CoverArt(seed: widget.cover.seed, size: size);
    var image = _image;
    var seed = widget.cover.seed;
    if (image == null || widget.startup?.settled == false) {
      final standIn = _standIn(context);
      if (standIn != null) {
        // With the seed it was drawn with: once found, the same file is the same image.
        image = FileImage(standIn.file);
        seed = standIn.seed;
      }
    }
    if (image == null) {
      _placeholderShown = true;
      return placeholder;
    }
    final filter = ThemeScope.maybeOf(context)?.coverFilter ?? CoverFilter.none;
    return ClipRRect(
      borderRadius: context.palette.radius(4),
      child: Image(
        image: coverImageFor(
          context,
          image,
          size,
          seed,
          strength: widget.filterStrength,
        ),
        filterQuality: filter == CoverFilter.monochrome
            ? FilterQuality.none
            : FilterQuality.medium,
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, sync) {
          if ((frame != null || sync) && !_shown) {
            _shown = true;
            _fading = _placeholderShown;
            _report();
          }
          if (!_shown) {
            _placeholderShown = true;
            return placeholder;
          }
          if (!_fading && !_placeholderShown) return child;
          return _FadeIn(
            key: ValueKey(widget.cover.identity),
            placeholder: placeholder,
            onDone: () {
              if (!mounted || !_fading) return;
              _fading = false;
              _report();
            },
            child: child,
          );
        },
        errorBuilder: (context, error, stack) {
          if (!_missing) {
            _missing = true;
            _report();
          }
          return placeholder;
        },
      ),
    );
  }
}

/// [child] fading in over [placeholder] once, as it's first built.
class _FadeIn extends StatefulWidget {
  const _FadeIn({
    super.key,
    required this.placeholder,
    required this.onDone,
    required this.child,
  });

  final Widget placeholder;
  final VoidCallback onDone;
  final Widget child;

  @override
  State<_FadeIn> createState() => _FadeInState();
}

class _FadeInState extends State<_FadeIn> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: _SongCoverState.fadeIn,
  );

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((status) {
      if (status != AnimationStatus.completed) return;
      setState(() {});
      widget.onDone();
    });
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_controller.isCompleted) return widget.child;
    return Stack(
      alignment: Alignment.center,
      children: [
        widget.placeholder,
        FadeTransition(opacity: _controller, child: widget.child),
      ],
    );
  }
}
