import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/album_covers.dart';
import '../data/audio_quality.dart';
import '../data/combined_search.dart';
import '../data/discover_deck.dart';
import '../l10n.dart';
import '../data/playlist_library.dart';
import '../data/source_settings.dart';
import '../data/queue_filter.dart';
import '../data/moods.dart';
import '../data/saved_songs.dart';
import '../playback/playback_queue.dart';
import '../playback/player_controller.dart';
import '../playback/youtube_playback.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/equalizer_panel.dart';
import '../widgets/spectrum_analyser.dart';
import '../widgets/lcd_display.dart';
import '../widgets/lyrics_panel.dart';
import '../widgets/player_panel.dart';
import '../widgets/menu_sheet.dart';
import '../widgets/queue_toast.dart';
import '../theme_controller.dart';
import '../widgets/scrolling_text.dart';
import '../widgets/song_tile.dart';
import '../widgets/share_sheet.dart';
import '../widgets/mood_sheet.dart';
import '../widgets/queue_filter_sheet.dart';
import '../widgets/playlist_picker.dart';
import '../widgets/song_cover.dart';
import '../widgets/song_info.dart';
import 'queue_screen.dart';
import '../widgets/song_names.dart';
import '../widgets/themed_icon.dart';
import '../widgets/trim_sheet.dart';
import '../widgets/trimmed_track.dart';
import '../data/recording_trims.dart';
import 'app_shell.dart';
import 'artist_screen.dart';
import '../widgets/player_navigation.dart';

const _id = 'Odtwarzacz';

/// Background tint of the players, from the album cover's colour like the reference app (the
/// placeholder's colour when there's no cover); changes fade.
class _CoverTint extends StatefulWidget {
  const _CoverTint({
    required this.track,
    required this.builder,
    required this.solid,
    this.startupSlot,
  });

  final NowPlaying track;

  /// The colour under "Jednolite tło odtwarzacza" ([PlayerBackground.solid]).
  final Color solid;
  final Widget Function(BuildContext context, Color tint) builder;

  /// Set for the mini player: its colour is remembered with its cover ([StartupCovers]) and
  /// tints it from the next start's first frame.
  final String? startupSlot;

  @override
  State<_CoverTint> createState() => _CoverTintState();
}

class _CoverTintState extends State<_CoverTint> {
  Color? _cover;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(_CoverTint old) {
    super.didUpdateWidget(old);
    if (old.track.cover.identity != widget.track.cover.identity) _resolve();
  }

  void _resolve() {
    final covers = AlbumCoversScope.maybeOf(context);
    if (covers == null) return;
    final track = widget.track;
    final slot = widget.startupSlot;
    final check = track.cover.identity;
    if (slot != null) {
      _cover ??= covers.startup?.of(slot, check)?.color;
    }
    covers
        .colorOf(track.cover)
        .then((color) {
          if (slot != null) covers.startup?.rememberColor(slot, check, color);
          if (mounted && identical(track, widget.track)) {
            setState(() => _cover = color);
          }
        })
        .catchError((Object e) => debugPrint('Cover colour failed: $e'));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final themes = ThemeScope.maybeOf(context);
    // A filtered cover's colour is the filter's.
    final filtered = _cover == null
        ? null
        : switch (themes?.coverFilter ?? CoverFilter.none) {
            CoverFilter.none => _cover,
            CoverFilter.lain => const Color(0xFF1C6478),
            // With a background of its own the screen is as much that colour as the dots'.
            CoverFilter.monochrome => Color.lerp(
              themes!.monochromeColor,
              themes.monochromeBackground ?? themes.monochromeColor,
              0.5,
            ),
          };
    final cover = filtered == null
        ? null
        : Color.lerp(_cover, filtered, themes?.coverFilterStrength ?? 1);
    final Color base;
    if (cover == null) {
      base = palette.colorForSeed(widget.track.coverSeed);
    } else {
      // Kept away from the background's own lightness, so the text on it stays readable
      // (placeholder colours already are).
      final dark = palette.background.computeLuminance() < 0.5;
      final hsl = HSLColor.fromColor(cover);
      base = hsl
          .withLightness(
            dark ? min(hsl.lightness, 0.5) : max(hsl.lightness, 0.55),
          )
          .toColor();
    }
    final tint = themes?.playerBackground == PlayerBackground.solid
        ? widget.solid
        : Color.lerp(base, palette.background, 0.45)!;
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: tint),
      duration: const Duration(milliseconds: 400),
      builder: (context, color, _) => widget.builder(context, color ?? tint),
    );
  }
}

/// Whether the player's times show what's left ("-1:23"): the seek bar's total and the panel's
/// LCD, switched by a tap on either and remembered like in Spotify.
abstract final class _RemainingTime {
  static const _key = 'player.show_remaining_time';

  /// Kept across opens of the full player so it never shows the other time for a frame.
  static final shown = ValueNotifier<bool>(false);
  static bool _loaded = false;

  static void load() {
    if (_loaded) return;
    _loaded = true;
    unawaited(
      SharedPreferences.getInstance().then((prefs) {
        shown.value = prefs.getBool(_key) ?? shown.value;
      }),
    );
  }

  static void toggle() {
    _loaded = true;
    final value = !shown.value;
    shown.value = value;
    unawaited(
      SharedPreferences.getInstance().then(
        (prefs) => prefs.setBool(_key, value),
      ),
    );
  }
}

/// Whether the full player showed its panel when it was last closed, for "Zaczynaj od: Ostatni
/// widok".
abstract final class _LastPanel {
  static const _key = 'player.cover_panel_shown';
  static bool? shown;

  static Future<void> load() async {
    shown ??= (await SharedPreferences.getInstance()).getBool(_key) ?? false;
  }

  static void remember(bool value) {
    shown = value;
    unawaited(
      SharedPreferences.getInstance().then(
        (prefs) => prefs.setBool(_key, value),
      ),
    );
  }
}

/// The cover's size in [NowPlayingScreen].
double _fullCoverSize(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return min(size.width - 48, size.height * 0.42);
}

/// Gets the full player's cover ready (found, decoded, filtered) as soon as a song is on, so
/// opening the player shows it in its first frame.
class _FullCoverReady extends StatefulWidget {
  const _FullCoverReady({required this.track, required this.child});

  final NowPlaying track;
  final Widget child;

  @override
  State<_FullCoverReady> createState() => _FullCoverReadyState();
}

class _FullCoverReadyState extends State<_FullCoverReady> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Also when the filter changes (coverImageFor depends on the theme scope).
    _prepare();
  }

  @override
  void didUpdateWidget(_FullCoverReady old) {
    super.didUpdateWidget(old);
    if (old.track.cover.identity != widget.track.cover.identity) _prepare();
  }

  void _prepare() => precacheSongCover(
    context,
    widget.track.cover,
    _fullCoverSize(context),
  ).catchError((Object e) => debugPrint('Preparing the cover failed: $e'));

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Card above the bottom bar showing what's playing; tap to open [NowPlayingScreen], long press
/// for quick actions ([_showQuickActions]).
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final player = PlayerScope.of(context);
    final track = player.current;
    if (track == null) return const SizedBox.shrink();
    final thin = palette.thinMiniPlayer;

    return _FullCoverReady(
      track: track,
      child: _CoverTint(
        track: track,
        startupSlot: 'mini',
        solid: palette.surfaceHigh,
        builder: (context, tint) => Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
          child: Material(
            color: tint,
            shape: palette.boxShape(8),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => NowPlayingScreen.open(context),
              onLongPress: () {
                final hit = PlaybackQueueScope.of(context).current;
                if (hit == null) return;
                _showQuickActions(context, hit);
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: thin
                        ? const EdgeInsets.fromLTRB(6, 2, 2, 2)
                        : const EdgeInsets.fromLTRB(8, 8, 4, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: _SwipeTracks(
                            child: Row(
                              children: [
                                SongCover(
                                  cover: track.cover,
                                  size: thin ? 28 : 40,
                                  startup: (
                                    slot: 'mini',
                                    check: track.cover.identity,
                                    settled: true,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: thin
                                      ? ScrollingText(
                                          '${track.shownArtist(context)} - '
                                          '${track.shownTitle(context)}',
                                          style: TextStyle(
                                            fontSize: AppFontSize.small,
                                            color: palette.accent,
                                          ),
                                        )
                                      : Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            ScrollingText(
                                              track.shownTitle(context),
                                              style: const TextStyle(
                                                fontSize: AppFontSize.body,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                            ScrollingText(
                                              withFullAlbumLabel(
                                                PlaybackQueueScope.of(context)
                                                    .current,
                                                track.shownArtist(context),
                                              ),
                                              style: TextStyle(
                                                fontSize: AppFontSize.small,
                                                color: palette.textSecondary,
                                              ),
                                            ),
                                          ],
                                        ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        _AddToPlaylistButton(
                          hit: PlaybackQueueScope.of(context).current,
                          size: thin ? 20 : null,
                          compact: thin,
                        ),
                        _LikeButton(
                          hit: PlaybackQueueScope.of(context).current,
                          size: thin ? 20 : null,
                          compact: thin,
                        ),
                        IconButton(
                          tooltip: player.playing
                              ? l10n.nowPlayingPause
                              : l10n.commonPlay,
                          icon: ThemedIcon(
                            player.playing ? Icons.pause : Icons.play_arrow,
                            size: thin ? 24 : 30,
                          ),
                          visualDensity: thin ? VisualDensity.compact : null,
                          onPressed: player.togglePlay,
                        ),
                      ],
                    ),
                  ),
                  _ProgressLine(player: player),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Dodaj do playlisty" by the song's title: full when a playlist has the song, like the heart.
class _AddToPlaylistButton extends StatelessWidget {
  const _AddToPlaylistButton({
    required this.hit,
    this.size,
    this.compact = false,
  });

  final SearchHit? hit;
  final double? size;

  /// For the thin mini player ([AppPalette.thinMiniPlayer]).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final hit = this.hit;
    final added =
        hit != null &&
        (PlaylistLibraryScope.maybeOf(context)?.playlistsWith(hit).isNotEmpty ??
            false);
    return IconButton(
      tooltip: l10n.commonAddToPlaylist,
      visualDensity: compact ? VisualDensity.compact : null,
      icon: ThemedIcon(
        added ? Icons.add_circle : Icons.add_circle_outline,
        size: size,
        color: added ? context.palette.accent : null,
      ),
      onPressed: () {
        final entry = hit == null ? null : playlistMenuEntry(context, [hit]);
        entry?.onTap?.call();
      },
    );
  }
}

/// The players' heart: one tap likes the song or takes the like back.
class _LikeButton extends StatelessWidget {
  const _LikeButton({required this.hit, this.size, this.compact = false});

  final SearchHit? hit;
  final double? size;

  /// For the thin mini player ([AppPalette.thinMiniPlayer]).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final hit = this.hit;
    final likedSongs = LikedSongsScope.maybeOf(context);
    if (likedSongs == null) return const SizedBox.shrink();
    // The song shown before its queue is back (QueueSession.showSaved): its place kept, so the
    // buttons don't move when the heart comes — empty or full, it isn't known yet.
    if (hit == null) {
      return Visibility.maintain(
        visible: false,
        child: IconButton(
          onPressed: null,
          visualDensity: compact ? VisualDensity.compact : null,
          icon: ThemedIcon(Icons.favorite_border, size: size),
        ),
      );
    }
    final liked = likedSongs.contains(hit);
    return IconButton(
      tooltip: liked ? l10n.commonUnlike : l10n.commonLike,
      visualDensity: compact ? VisualDensity.compact : null,
      icon: ThemedIcon(
        liked ? Icons.favorite : Icons.favorite_border,
        size: size,
        color: liked ? context.palette.accent : null,
      ),
      onPressed: () => likedSongs.toggle(hit),
    );
  }
}

/// Held mini player: a few buttons just above it, so the common things need no menu
/// (Juxtopposed's redesign); "Więcej" opens the full song menu.
Future<void> _showQuickActions(BuildContext context, SearchHit hit) {
  final saved = SavedSongsScope.maybeOf(context);
  final moods = MoodLibraryScope.maybeOf(context);
  final playlist = playlistMenuEntry(context, [hit]);
  final box = context.findRenderObject() as RenderBox?;
  final top = box == null
      ? MediaQuery.sizeOf(context).height / 2
      : box.localToGlobal(Offset.zero).dy;
  return showGeneralDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: l10n.commonClose,
    barrierColor: Colors.black38,
    transitionDuration: const Duration(milliseconds: 120),
    pageBuilder: (dialogContext, _, _) {
      final palette = dialogContext.palette;
      Widget action(IconData icon, String label, VoidCallback onTap) =>
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Material(
                color: palette.surfaceHigh,
                shape: palette.boxShape(12),
                child: InkWell(
                  onTap: () {
                    Navigator.of(dialogContext).pop();
                    onTap();
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ThemedIcon(icon),
                        const SizedBox(height: 4),
                        ScrollingText(
                          label,
                          style: const TextStyle(fontSize: AppFontSize.badge),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
      return Stack(
        children: [
          Positioned(
            left: 8,
            right: 8,
            top: max(top - 80, 0),
            child: Row(
              children: [
                if (moods != null)
                  action(
                    moodIcon,
                    l10n.nowPlayingMood,
                    () => showMoodPicker(context, hit),
                  ),
                if (saved != null)
                  saved.contains(hit)
                      ? action(
                          Icons.bookmark,
                          l10n.nowPlayingSaved,
                          () => saved.toggle(hit),
                        )
                      : action(
                          Icons.bookmark_border,
                          l10n.nowPlayingSaveForLater,
                          () => saved.toggle(hit),
                        ),
                if (playlist?.onTap case final onTap?)
                  action(
                    Icons.add_circle_outline,
                    l10n.nowPlayingPlaylist,
                    onTap,
                  ),
                action(
                  Icons.more_horiz,
                  l10n.nowPlayingMore,
                  () => showSongMenu(
                    context,
                    hit,
                    idPrefix: 'Mini odtwarzacz › Menu utworu',
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

/// The mini player's song: dragged sideways like in the reference app — left for the next song,
/// right for the previous one (always that song, not the start of this one). Past a quarter of
/// its width it slides out and the new song slides in from the other side; without a song to
/// go to it only gives a little and springs back.
class _SwipeTracks extends StatefulWidget {
  const _SwipeTracks({required this.child});

  final Widget child;

  @override
  State<_SwipeTracks> createState() => _SwipeTracksState();
}

class _SwipeTracksState extends State<_SwipeTracks>
    with SingleTickerProviderStateMixin {
  late final _offset = AnimationController.unbounded(vsync: this);
  double _drag = 0;
  double _width = 0;

  static const _slide = Duration(milliseconds: 160);

  bool _can(double drag, PlaybackQueue queue) =>
      drag < 0 ? queue.hasNext : queue.hasPrevious;

  void _update(DragUpdateDetails details, PlaybackQueue queue) {
    _drag += details.primaryDelta!;
    // Nowhere to go that way: it only gives a little.
    _offset.value = _can(_drag, queue) ? _drag : _drag * 0.2;
  }

  Future<void> _end(PlaybackQueue queue) async {
    final drag = _drag;
    _drag = 0;
    if (drag.abs() < _width / 4 || !_can(drag, queue)) {
      await _offset.animateTo(0, duration: _slide, curve: Curves.easeOut);
      return;
    }
    final next = drag < 0;
    await _offset.animateTo(
      next ? -_width : _width,
      duration: _slide,
      curve: Curves.easeIn,
    );
    if (!mounted) return;
    unawaited(
      runQueueAction(
        context,
        (onStatus) => next
            ? queue.next(onStatus: onStatus)
            : queue.previous(restart: false, onStatus: onStatus),
      ),
    );
    _offset.value = next ? _width : -_width;
    await _offset.animateTo(0, duration: _slide, curve: Curves.easeOut);
  }

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final queue = PlaybackQueueScope.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        _width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragUpdate: (d) => _update(d, queue),
          onHorizontalDragEnd: (_) => _end(queue),
          onHorizontalDragCancel: () => _end(queue),
          child: ClipRect(
            child: AnimatedBuilder(
              animation: _offset,
              child: widget.child,
              builder: (context, child) => Transform.translate(
                offset: Offset(_offset.value, 0),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ProgressLine extends StatelessWidget {
  const _ProgressLine({required this.player});

  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return StreamBuilder<Duration>(
      stream: player.position,
      initialData: player.currentPosition,
      builder: (context, snapshot) {
        final total = player.duration?.inMilliseconds ?? 0;
        final done = snapshot.data?.inMilliseconds ?? 0;
        return LinearProgressIndicator(
          value: total == 0 ? 0 : (done / total).clamp(0.0, 1.0),
          minHeight: 2,
          color: palette.textPrimary,
          backgroundColor: palette.textPrimary.withValues(alpha: 0.2),
        );
      },
    );
  }
}

/// How much of "Informacje o utworze" shows below the full player before scrolling.
const _infoPeek = 44.0;

/// Full-screen player ("Teraz odtwarzane"), slid up from the mini player; scrolled down, the
/// song's details ([SongInfoCard]).
class NowPlayingScreen extends StatefulWidget {
  const NowPlayingScreen({super.key});

  /// Opens on the root navigator, so it covers the bottom bar like in the reference app.
  static Future<void> open(BuildContext context) {
    QueueToastScope.maybeOf(context)?.hide();
    final shell = AppShell.maybeOf(context);
    late final PageRouteBuilder<void> player;
    Future<void> openInTab(Route<void> route) {
      final navigator = player.navigator;
      if (shell == null || !shell.mounted || navigator == null) {
        return (navigator ?? Navigator.of(context)).push(route);
      }
      if (player.isActive) {
        navigator.popUntil((r) => r == player);
        navigator.pop();
      }
      return shell.pushInCurrentTab(route);
    }

    player = PageRouteBuilder<void>(
      pageBuilder: (_, _, _) =>
          PlayerNavigation(open: openInTab, child: const NowPlayingScreen()),
      transitionsBuilder: (_, animation, _, child) => SlideTransition(
        position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(
          CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        ),
        child: child,
      ),
    );
    return Navigator.of(context, rootNavigator: true).push(player);
  }

  /// The song in the YouTube app (inside its playlist when played from one), from the moment
  /// this app's player is at; the player pauses so the two don't play over each other.
  static Future<void> _openInYouTube(
    BuildContext context,
    PlayerController player,
    Uri uri, {
    bool fromHere = true,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final at = player.currentPosition;
    if (player.playing) await player.togglePlay();
    if (!await openInYouTube(fromHere ? youTubeUriAt(uri, at) : uri)) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.nowPlayingYouTubeOpenFailed)),
      );
    }
  }

  /// With a music video as well as the song, asks which of them; the video from its start —
  /// it doesn't run in step with the song.
  static Future<void> _chooseOnYouTube(
    BuildContext context,
    PlayerController player, {
    required Uri? song,
    required Uri? musicVideo,
  }) async {
    if (musicVideo == null || song == null) {
      final uri = (song ?? musicVideo)!;
      return _openInYouTube(context, player, uri, fromHere: song != null);
    }
    await showMenuSheet(
      context,
      idPrefix: '$_id › Otwórz w YouTube',
      entries: [
        MenuSheetEntry(
          Icons.music_note_outlined,
          l10n.nowPlayingSongOnYouTube,
          subtitle: l10n.nowPlayingSongOnYouTubeSubtitle,
          onTap: () => _openInYouTube(context, player, song),
        ),
        MenuSheetEntry(
          Icons.movie_outlined,
          l10n.nowPlayingMusicVideoOnYouTube,
          subtitle: l10n.nowPlayingMusicVideoOnYouTubeSubtitle,
          onTap: () =>
              _openInYouTube(context, player, musicVideo, fromHere: false),
        ),
      ],
    );
  }

  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen> {
  /// The panel or the cover, once tapped in this open of the player.
  bool? _panel;

  @override
  void initState() {
    super.initState();
    _RemainingTime.load();
    if (_LastPanel.shown == null) {
      _LastPanel.load().then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  void _showPanel(bool value) {
    setState(() => _panel = value);
    _LastPanel.remember(value);
  }

  void _cycleRepeat(BuildContext context, PlaybackQueue queue) {
    queue.cycleRepeat();
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    if (!queue.sleepAfterSong) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(l10n.nowPlayingStopAfterSongNote),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final player = PlayerScope.of(context);
    final queue = PlaybackQueueScope.of(context);
    final track = player.current;
    if (track == null) {
      // Playback failed or was cleared while this screen was open.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) Navigator.of(context).maybePop();
      });
      return const Scaffold();
    }
    final youTubeUri = queue.currentYouTubeUri;
    final musicVideoUri = queue.currentMusicVideoUri;
    final coverSize = _fullCoverSize(context);
    final queueFilter = QueueFilterScope.maybeOf(context);
    final themes = ThemeScope.maybeOf(context);
    final panelParts = themes?.shownCoverPanelParts ?? const [];
    final showPanel =
        panelParts.isNotEmpty &&
        (_panel ??
            switch (themes!.coverPanelStart) {
              CoverPanelStart.theme =>
                palette.panelFirst || (_LastPanel.shown ?? false),
              CoverPanelStart.last => _LastPanel.shown ?? false,
              CoverPanelStart.cover => false,
              CoverPanelStart.panel => true,
            });

    return _CoverTint(
      track: track,
      solid: palette.background,
      builder: (context, tint) => Scaffold(
        body: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [tint, palette.background],
            ),
          ),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) => ListView(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                children: [
                  SizedBox(
                    // The info card's top shows below the player, so it's clear there's more.
                    height: max(constraints.maxHeight - _infoPeek, 0),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            IconButton(
                              tooltip: l10n.nowPlayingCollapse,
                              icon: ThemedIcon(
                                Icons.keyboard_arrow_down,
                                size: 32,
                              ),
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                            Expanded(
                              child: Column(
                                children: [
                                  Text(
                                    track.playlistName != null
                                        ? l10n.nowPlayingFromPlaylist
                                        : track.searchQuery != null
                                        ? l10n.nowPlayingFromSearch
                                        : l10n.nowPlayingNowPlaying,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontSize: AppFontSize.small,
                                    ),
                                  ),
                                  if (track.playlistName != null ||
                                      track.searchQuery != null)
                                    ScrollingText(
                                      switch (track.playlistName) {
                                        final name? => shownQueueName(name),
                                        null => l10n.nowPlayingSearchQuery(
                                          track.searchQuery!,
                                        ),
                                      },
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: AppFontSize.body,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            // Balances "Zwiń"; the menu is down by the thumb.
                            const SizedBox(width: 48),
                          ],
                        ),
                        Expanded(
                          child: Center(
                            child: _CoverWindow(
                              show: palette.windowTitleBar,
                              width: coverSize,
                              panelShown: showPanel,
                              canShowPanel: panelParts.isNotEmpty,
                              onShowPanel: _showPanel,
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 200),
                                child: showPanel
                                    ? PlayerPanel(
                                        key: const ValueKey('panel'),
                                        size: coverSize,
                                        parts: panelParts,
                                        onClose: () => _showPanel(false),
                                        partBuilder: (context, part) =>
                                            switch (part) {
                                              CoverPanelPart.lcd =>
                                                ValueListenableBuilder<bool>(
                                                  valueListenable:
                                                      _RemainingTime.shown,
                                                  builder:
                                                      (
                                                        context,
                                                        remaining,
                                                        _,
                                                      ) => LcdDisplay(
                                                        player: player,
                                                        track: track,
                                                        names:
                                                            '${track.shownArtist(context)} - ${track.shownTitle(context)}',
                                                        quality: playingQuality(
                                                          track,
                                                          serverPath: queue
                                                              .current
                                                              ?.serverFile
                                                              ?.path,
                                                          duration:
                                                              player.duration,
                                                        ).short,
                                                        showRemaining:
                                                            remaining,
                                                        onToggleRemaining:
                                                            _RemainingTime
                                                                .toggle,
                                                      ),
                                                ),
                                              CoverPanelPart.spectrum =>
                                                SpectrumAnalyser(
                                                  player: player,
                                                  track: track,
                                                ),
                                              CoverPanelPart.equalizer =>
                                                const EqualizerPanel(),
                                            },
                                      )
                                    : GestureDetector(
                                        key: const ValueKey('cover'),
                                        onTap: panelParts.isEmpty
                                            ? null
                                            : () => _showPanel(true),
                                        child: SongCover(
                                          cover: track.cover,
                                          size: coverSize,
                                        ),
                                      ),
                              ),
                            ),
                          ),
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  CopyableName(
                                    text: '${track.artist} - ${track.title}',
                                    child: ScrollingText(
                                      track.shownTitle(context),
                                      style: const TextStyle(
                                        fontSize: AppFontSize.largeTitle,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  CopyableName(
                                    text: track.artist,
                                    onTap: switch (queue.current) {
                                      final hit? => () => openArtistOf(
                                        context,
                                        hit,
                                      ),
                                      null => null,
                                    },
                                    child: ScrollingText(
                                      withFullAlbumLabel(
                                        queue.current,
                                        track.shownArtist(context),
                                      ),
                                      style: TextStyle(
                                        fontSize: AppFontSize.listTitle,
                                        color: palette.textSecondary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (queue.current case final hit?)
                              _MoodButton(hit: hit),
                            _AddToPlaylistButton(hit: queue.current, size: 30),
                            _LikeButton(hit: queue.current, size: 30),
                          ],
                        ),
                        const SizedBox(height: 12),
                        _SeekBar(player: player),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _PlayerKey(
                              toggle: true,
                              tooltip: queue.shuffle
                                  ? l10n.nowPlayingShuffleOn
                                  : l10n.nowPlayingShuffleOff,
                              icon: _ToggleIcon(
                                Icons.shuffle,
                                on: queue.shuffle,
                              ),
                              onPressed: () => queue.setShuffle(!queue.shuffle),
                            ),
                            _PlayerKey(
                              tooltip: l10n.nowPlayingPrevious,
                              icon: ThemedIcon(Icons.skip_previous, size: 40),
                              // Restarts the song, or near its start goes back (PlaybackQueue.previous).
                              onPressed: () => runQueueAction(
                                context,
                                (onStatus) =>
                                    queue.previous(onStatus: onStatus),
                              ),
                            ),
                            Material(
                              color: palette.textPrimary,
                              shape: palette.buttonShape,
                              child: IconButton(
                                tooltip: player.playing
                                    ? l10n.nowPlayingPause
                                    : l10n.commonPlay,
                                iconSize: 44,
                                padding: const EdgeInsets.all(12),
                                color: palette.background,
                                icon: ThemedIcon(
                                  player.playing
                                      ? Icons.pause
                                      : Icons.play_arrow,
                                ),
                                onPressed: player.togglePlay,
                              ),
                            ),
                            _PlayerKey(
                              tooltip: l10n.nowPlayingNext,
                              icon: ThemedIcon(Icons.skip_next, size: 40),
                              onPressed: queue.hasNext
                                  ? () => runQueueAction(
                                      context,
                                      (onStatus) =>
                                          queue.next(onStatus: onStatus),
                                    )
                                  : null,
                            ),
                            // The sleep timer moved to the song's menu.
                            _PlayerKey(
                              toggle: true,
                              tooltip: queue.sleepAfterSong
                                  ? l10n.nowPlayingStopAfterSong
                                  : switch (queue.repeat) {
                                      QueueRepeat.off =>
                                        l10n.nowPlayingRepeatOff,
                                      QueueRepeat.all =>
                                        l10n.nowPlayingRepeatAll,
                                      QueueRepeat.one =>
                                        l10n.nowPlayingRepeatOne,
                                    },
                              icon: _ToggleIcon(
                                queue.sleepAfterSong
                                    ? Icons.stop_circle_outlined
                                    : queue.repeat == QueueRepeat.one
                                    ? Icons.repeat_one
                                    : Icons.repeat,
                                on:
                                    queue.sleepAfterSong ||
                                    queue.repeat != QueueRepeat.off,
                              ),
                              onPressed: () => _cycleRepeat(context, queue),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            IconButton(
                              tooltip: l10n.commonOpenInYouTube,
                              icon: ThemedIcon(Icons.smart_display_outlined),
                              onPressed:
                                  youTubeUri == null && musicVideoUri == null
                                  ? null
                                  : () => NowPlayingScreen._chooseOnYouTube(
                                      context,
                                      player,
                                      song: youTubeUri,
                                      musicVideo: musicVideoUri,
                                    ),
                            ),
                            IconButton(
                              tooltip: queueFilter?.active ?? false
                                  ? l10n.nowPlayingQueueFilterOn
                                  : l10n.nowPlayingQueueFilterOff,
                              icon: ThemedIcon(
                                Icons.filter_list,
                                color: queueFilter?.active ?? false
                                    ? palette.accent
                                    : null,
                              ),
                              onPressed: queueFilter == null
                                  ? null
                                  : () => showQueueFilterSheet(context),
                            ),
                            IconButton(
                              tooltip: l10n.commonShare,
                              icon: ThemedIcon(Icons.share_outlined),
                              onPressed: queue.current == null
                                  ? null
                                  : () => showSongShareSheet(
                                      context,
                                      queue.current!,
                                      idPrefix: _id,
                                    ),
                            ),
                            IconButton(
                              tooltip: l10n.nowPlayingQueue,
                              icon: ThemedIcon(Icons.queue_music),
                              onPressed: () => QueueScreen.open(context),
                            ),
                            IconButton(
                              tooltip: l10n.nowPlayingMenu,
                              icon: ThemedIcon(Icons.more_vert),
                              onPressed: () {
                                final hit = queue.current;
                                if (hit == null) return;
                                showSongMenu(
                                  context,
                                  hit,
                                  idPrefix: '$_id › Menu (⋮)',
                                  quickExtra: [?trimEntry(context, hit)],
                                );
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                      ],
                    ),
                  ),
                  // The lyrics peek out under the player; the song's details below them.
                  if (queue.current != null) ...[
                    if (SourceSettingsScope.maybeOf(context)?.lyrics ??
                        true) ...[
                      const LyricsPanel(
                        fullScreenControls: _LyricsScreenControls(),
                      ),
                      const SizedBox(height: 16),
                    ],
                    SongInfoCard(hit: queue.current!, track: track),
                  ],
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Under the lyrics on the whole screen: the seek bar and previous / play / next.
class _LyricsScreenControls extends StatelessWidget {
  const _LyricsScreenControls();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final player = PlayerScope.of(context);
    final queue = PlaybackQueueScope.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 8, top: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _SeekBar(player: player),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _PlayerKey(
                tooltip: l10n.nowPlayingPrevious,
                icon: ThemedIcon(Icons.skip_previous, size: 32),
                onPressed: () => runQueueAction(
                  context,
                  (onStatus) => queue.previous(onStatus: onStatus),
                ),
              ),
              const SizedBox(width: 16),
              Material(
                color: palette.textPrimary,
                shape: palette.buttonShape,
                child: IconButton(
                  tooltip: player.playing
                      ? l10n.nowPlayingPause
                      : l10n.commonPlay,
                  iconSize: 32,
                  color: palette.background,
                  icon: ThemedIcon(
                    player.playing ? Icons.pause : Icons.play_arrow,
                  ),
                  onPressed: player.togglePlay,
                ),
              ),
              const SizedBox(width: 16),
              _PlayerKey(
                tooltip: l10n.nowPlayingNext,
                icon: ThemedIcon(Icons.skip_next, size: 32),
                onPressed: queue.hasNext
                    ? () => runQueueAction(
                        context,
                        (onStatus) => queue.next(onStatus: onStatus),
                      )
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The song's moods (accent when it's in any), tapped to change them; in place of "Polub".
class _MoodButton extends StatelessWidget {
  const _MoodButton({required this.hit});

  final SearchHit hit;

  @override
  Widget build(BuildContext context) {
    final names = MoodLibraryScope.of(context).moodNameListOfHit(hit);
    return IconButton(
      tooltip: names.isEmpty
          ? l10n.nowPlayingMood
          : l10n.nowPlayingMoodNames(names.join(', ')),
      icon: ThemedIcon(
        moodIcon,
        size: 28,
        color: names.isEmpty ? null : context.palette.accent,
      ),
      onPressed: () => showMoodPicker(context, hit),
    );
  }
}

/// [theme] with a track showing what [trim] cuts off the song greyed out.
SliderThemeData _trimmed(
  SliderThemeData theme,
  RecordingTrim trim,
  Duration total,
  AppPalette palette,
) => trim.isEmpty
    ? theme
    : theme.copyWith(
        trackShape: TrimmedTrackShape(
          inner: theme.trackShape ?? const RoundedRectSliderTrackShape(),
          trim: trim,
          total: total,
          cutColor: trimCutColor(palette),
        ),
      );

/// Position slider with elapsed / total time; dragging only seeks on release. Tapping the
/// total time switches it to the time left (and back), remembered like in Spotify.
class _SeekBar extends StatefulWidget {
  const _SeekBar({required this.player});

  final PlayerController player;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  double? _dragMs;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final total = widget.player.duration ?? Duration.zero;
    final trim = widget.player.trim;
    final end = trim.end ?? total;
    return StreamBuilder<Duration>(
      stream: widget.player.position,
      initialData: widget.player.currentPosition,
      builder: (context, snapshot) {
        final maxMs = max(total.inMilliseconds.toDouble(), 1.0);
        final positionMs =
            _dragMs ??
            (snapshot.data?.inMilliseconds.toDouble() ?? 0).clamp(0.0, maxMs);
        return Column(
          children: [
            SliderTheme(
              data: _trimmed(
                palette.grooveSlider
                    ? SliderTheme.of(context).copyWith(
                        trackHeight: 6,
                        trackShape: const RectangularSliderTrackShape(),
                        thumbShape: _BlockThumbShape(palette.chip),
                        overlayShape: SliderComponentShape.noOverlay,
                        activeTrackColor: palette.accent,
                        inactiveTrackColor: palette.lcdBack,
                      )
                    : SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 6,
                        ),
                        overlayShape: SliderComponentShape.noOverlay,
                        activeTrackColor: palette.textPrimary,
                        inactiveTrackColor: palette.textPrimary.withValues(
                          alpha: 0.25,
                        ),
                        thumbColor: palette.textPrimary,
                      ),
                trim,
                total,
                palette,
              ),
              child: Slider(
                value: positionMs,
                max: maxMs,
                onChanged: total == Duration.zero
                    ? null
                    : (v) => setState(() => _dragMs = v),
                onChangeEnd: (v) {
                  widget.player.seek(Duration(milliseconds: v.round()));
                  setState(() => _dragMs = null);
                },
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  formatPlayerTime(Duration(milliseconds: positionMs.round())),
                  style: TextStyle(
                    fontSize: AppFontSize.caption,
                    color: palette.textSecondary,
                  ),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _RemainingTime.toggle,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 24),
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _RemainingTime.shown,
                      builder: (context, remaining, _) => Text(
                        remaining
                            ? '-${formatPlayerTime(end - Duration(milliseconds: positionMs.round()))}'
                            : formatPlayerTime(total),
                        style: TextStyle(
                          fontSize: AppFontSize.caption,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// The cover or the panel, under a [WindowTitleBar] when the theme draws one: ˅ collapses the
/// player, the other button swaps the panel and the cover (or is left out with no panel).
class _CoverWindow extends StatelessWidget {
  const _CoverWindow({
    required this.show,
    required this.width,
    required this.panelShown,
    required this.canShowPanel,
    required this.onShowPanel,
    required this.child,
  });

  final bool show;
  final double width;
  final bool panelShown;
  final bool canShowPanel;
  final ValueChanged<bool> onShowPanel;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!show) return child;
    final themes = ThemeScope.maybeOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final name = themes == null
        ? ''
        : dark
        ? themes.dark.name
        : themes.light.name;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        WindowTitleBar(
          title: name,
          width: width,
          leading: WindowTitleButton(
            icon: Icons.keyboard_arrow_down,
            tooltip: l10n.nowPlayingCollapse,
            onTap: () => Navigator.of(context).pop(),
          ),
          trailing: canShowPanel
              ? WindowTitleButton(
                  icon: panelShown ? Icons.close : Icons.dashboard_outlined,
                  tooltip: panelShown
                      ? l10n.nowPlayingShowCover
                      : l10n.nowPlayingShowPanel,
                  onTap: () => onShowPanel(!panelShown),
                )
              : null,
        ),
        child,
      ],
    );
  }
}

/// A button of the player's row: a plain icon, or — with [AppPalette.bevel] — a raised key like
/// an old desktop player's, light like play's, or darker for shuffle and repeat ([toggle]).
class _PlayerKey extends StatelessWidget {
  const _PlayerKey({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.toggle = false,
  });

  final String tooltip;
  final Widget icon;
  final VoidCallback? onPressed;
  final bool toggle;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (!palette.bevel) {
      return IconButton(tooltip: tooltip, icon: icon, onPressed: onPressed);
    }
    final face = toggle ? palette.chip : palette.textPrimary;
    final glyph = toggle ? palette.textPrimary : palette.background;
    return Material(
      color: onPressed == null ? face.withValues(alpha: 0.5) : face,
      shape: const BevelBorder(),
      child: IconButton(
        tooltip: tooltip,
        color: glyph,
        disabledColor: glyph.withValues(alpha: 0.5),
        padding: EdgeInsets.symmetric(
          horizontal: toggle ? 12 : 8,
          vertical: toggle ? 8 : 6,
        ),
        icon: icon,
        onPressed: onPressed,
      ),
    );
  }
}

/// Shuffle's or repeat's icon: accent while on, or — with [AppPalette.ledToggles] — a lamp under
/// it that lights up.
class _ToggleIcon extends StatelessWidget {
  const _ToggleIcon(this.icon, {required this.on});

  final IconData icon;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (!palette.ledToggles) {
      return ThemedIcon(icon, size: 28, color: on ? palette.accent : null);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ThemedIcon(icon, size: 24),
        const SizedBox(height: 3),
        Container(
          width: 14,
          height: 4,
          color: on ? palette.accent : palette.accent.withValues(alpha: 0.15),
        ),
      ],
    );
  }
}

/// The seek bar's thumb in [AppPalette.grooveSlider]: a raised block.
class _BlockThumbShape extends SliderComponentShape {
  const _BlockThumbShape(this.color);

  final Color color;

  static const _size = Size(12, 20);

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => _size;

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final rect = Rect.fromCenter(
      center: center,
      width: _size.width,
      height: _size.height,
    );
    context.canvas.drawRect(rect, Paint()..color = color);
    const BevelBorder().paint(context.canvas, rect);
  }
}
