import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/combined_search.dart';
import '../data/database_sync.dart';
import '../data/latin_names.dart';
import '../data/lyrics.dart';
import '../data/lyrics_offsets.dart';
import '../data/lyrics_transliteration.dart';
import '../data/recording_tracklists.dart';
import '../data/recordings.dart';
import '../l10n.dart';
import '../playback/playback_queue.dart';
import '../playback/player_controller.dart';
import '../theme.dart';
import '../theme_controller.dart';
import 'common.dart';
import 'keep_screen_on.dart';
import 'scrolling_text.dart';
import 'song_names.dart';
import 'themed_icon.dart';
import 'tracklist_card.dart';

/// The Latin text (true) or the original for [hit], as the button last switched it.
typedef _LatinChoice = ({SearchHit hit, bool latin});

/// The song's lyrics from MusicDatabase's server or else LRCLIB ([LyricsFinder]): time-synced
/// lines follow the song (the current one highlighted, kept in view), shifted as the user set
/// for the recording ([LyricsOffsets]), else the plain text. Of a recording whose songs are
/// listed ([RecordingTracklists]) they are the song's being heard, from where it starts. A card under the full player, or
/// the whole screen, where a pinch sizes the text.
class LyricsPanel extends StatefulWidget {
  /// The card; [fullScreenControls] go under the lyrics once opened on the whole screen.
  const LyricsPanel({super.key, this.fullScreenControls, this.finder})
    : fullScreen = false,
      _latinChoice = null;

  const LyricsPanel._fullScreen(
    ValueNotifier<_LatinChoice?> this._latinChoice, {
    this.fullScreenControls,
    this.finder,
  }) : fullScreen = true;

  final bool fullScreen;
  final Widget? fullScreenControls;

  /// [LyricsFinder.instance] unless given.
  final LyricsFinder? finder;

  /// The card's choice, shared with the full screen opened from it.
  final ValueNotifier<_LatinChoice?>? _latinChoice;

  @override
  State<LyricsPanel> createState() => _LyricsPanelState();
}

class _LyricsPanelState extends State<LyricsPanel> {
  static const _scaleKey = 'lyrics.full_screen_scale';
  static const _minScale = 0.6;
  static const _maxScale = 2.5;

  /// Kept across opens so the text never shows at another size for a frame.
  static double? _rememberedScale;

  /// The song whose lyrics are shown: the one playing, or the one heard inside it.
  SearchHit? _hit;

  /// `null`: nothing to look up (between the listed songs, a muted one).
  Future<Lyrics?>? _lyrics;
  PlayerController? _player;
  StreamSubscription<Duration>? _positions;

  /// The listed songs of the recording playing, and which one is heard.
  RecordingTracklist? _list;
  int? _heard;
  Future<List<Uri>> Function()? _servers;
  final _lineKeys = <int, GlobalKey>{};
  final _scroll = ScrollController();
  int _shownLine = -1;
  late final _latinChoice = widget._latinChoice ?? ValueNotifier(null);

  double _scale = _rememberedScale ?? 1;
  final _pointers = <int, Offset>{};
  ({double distance, double scale})? _pinch;

  @override
  void initState() {
    super.initState();
    _latinChoice.addListener(_changed);
    if (widget.fullScreen && _rememberedScale == null) unawaited(_loadScale());
  }

  @override
  void dispose() {
    _positions?.cancel();
    _latinChoice.removeListener(_changed);
    if (widget._latinChoice == null) _latinChoice.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  Future<void> _loadScale() async {
    try {
      final scale = (await SharedPreferences.getInstance()).getDouble(
        _scaleKey,
      );
      _rememberedScale = scale ?? 1;
      if (scale != null && mounted) setState(() => _scale = scale);
    } catch (e) {
      debugPrint('Loading the lyrics text size failed: $e');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _servers = DatabaseSyncScope.maybeOf(context)?.serverAddresses;
    final player = PlayerScope.of(context);
    if (player != _player) {
      _player = player;
      _positions?.cancel();
      _positions = player.positionChanges.listen((at) {
        if (_list?.indexAt(at) != _heard) setState(_findLyrics);
      });
    }
    _findLyrics();
  }

  LyricsFinder get _finder => widget.finder ?? LyricsFinder.instance;

  TracklistEntry? get _entry => _heard == null ? null : _list?.entries[_heard!];

  /// Where the song heard starts in the recording playing, and where the next one does.
  Duration get _songStart => _entry?.start ?? Duration.zero;
  Duration? get _songEnd => _heard == null
      ? null
      : _list?.entries.elementAtOrNull(_heard! + 1)?.start;

  void _findLyrics() {
    final playing = PlaybackQueueScope.of(context).current;
    final recording = _player?.current?.recording;
    final list = _list = recording == null
        ? null
        : RecordingTracklistsScope.maybeOf(context)?.tracklistOf(recording);
    final heard = _heard = list?.indexAt(_player!.currentPosition);
    final entry = _entry;
    final SearchHit? hit;
    if (list == null || list.isEmpty) {
      hit = playing;
      if (hit == null) return;
    } else {
      hit = entry == null || entry.muted
          ? null
          : tracklistHits(context, recording!, list)[heard!];
    }
    if (_lyrics != null && identical(hit, _hit)) return;
    _hit = hit;
    _lyrics = hit == null
        ? null
        // A name alone would find some other song's words.
        : entry != null && entry.artist == null && !hit.inMainDatabase
        ? Future.value()
        : _finder.find(hit, servers: _servers);
    _lineKeys.clear();
    _shownLine = -1;
  }

  void _keepInView(int line) {
    if (line == _shownLine) return;
    _shownLine = line;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Only the lyrics scroll: Scrollable.ensureVisible would move the whole player too.
      final row = _lineKeys[_shownLine]?.currentContext?.findRenderObject();
      if (row == null || !_scroll.hasClients) return;
      final offset = RenderAbstractViewport.of(row)
          .getOffsetToReveal(row, widget.fullScreen ? 0.4 : 0.35)
          .offset;
      _scroll.animateTo(
        offset.clamp(0, _scroll.position.maxScrollExtent),
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  void _openFullScreen() {
    unawaited(
      Navigator.of(context, rootNavigator: true).push(
        PageRouteBuilder<void>(
          pageBuilder: (_, _, _) => _LyricsScreen(
            latinChoice: _latinChoice,
            controls: widget.fullScreenControls,
            finder: widget.finder,
          ),
          transitionsBuilder: (_, animation, _, child) =>
              FadeTransition(opacity: animation, child: child),
        ),
      ),
    );
  }

  // A Listener, not a scale gesture: that one would take the one-finger drags from the scroll.
  void _pointerDown(PointerDownEvent event) {
    _pointers[event.pointer] = event.position;
    if (_pointers.length == 2) {
      _pinch = (distance: _distance(), scale: _scale);
      setState(() {});
    }
  }

  void _pointerMove(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.position;
    final pinch = _pinch;
    if (pinch == null || _pointers.length < 2 || pinch.distance == 0) return;
    setState(() {
      _scale = (pinch.scale * _distance() / pinch.distance).clamp(
        _minScale,
        _maxScale,
      );
    });
  }

  void _pointerUp(PointerEvent event) {
    _pointers.remove(event.pointer);
    if (_pinch == null || _pointers.length >= 2) return;
    setState(() => _pinch = null);
    _rememberedScale = _scale;
    // The lines moved: bring the current one back into view.
    _shownLine = -1;
    unawaited(_saveScale());
  }

  Future<void> _saveScale() async {
    try {
      await (await SharedPreferences.getInstance()).setDouble(
        _scaleKey,
        _scale,
      );
    } catch (e) {
      debugPrint('Saving the lyrics text size failed: $e');
    }
  }

  double _distance() {
    final [a, b, ...] = _pointers.values.toList();
    return (a - b).distance;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (widget.fullScreen) {
      return FutureBuilder<Lyrics?>(
        future: _lyrics,
        builder: (context, snapshot) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _header(context, snapshot),
            Expanded(
              child: Listener(
                onPointerDown: _pointerDown,
                onPointerMove: _pointerMove,
                onPointerUp: _pointerUp,
                onPointerCancel: _pointerUp,
                child: _body(context, snapshot),
              ),
            ),
            _credit(context, snapshot),
            ?widget.fullScreenControls,
          ],
        ),
      );
    }
    return Container(
      height: 360,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      decoration: BoxDecoration(
        color: palette.surfaceHigh.withValues(alpha: 0.7),
        borderRadius: palette.radius(12),
      ),
      child: FutureBuilder<Lyrics?>(
        future: _lyrics,
        builder: (context, snapshot) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _header(context, snapshot),
            Expanded(child: _body(context, snapshot)),
            _credit(context, snapshot),
          ],
        ),
      ),
    );
  }

  /// The lyrics found, `null` while looking, on failure or with none.
  static Lyrics? _found(AsyncSnapshot<Lyrics?> snapshot) =>
      snapshot.connectionState == ConnectionState.done && !snapshot.hasError
      ? snapshot.data
      : null;

  bool get _offersLatin =>
      ThemeScope.maybeOf(context)
          ?.offersLyricsTransliteration(_hit?.mainSong?.language) ??
      false;

  /// "Transliteracja tekstów piosenek"'s Latin text, as switched by the button or else the
  /// setting ("Zawsze"); `null` for the original.
  Lyrics? _latinShown(Lyrics? found) {
    final choice = _latinChoice.value;
    final shows = choice != null && identical(choice.hit, _hit)
        ? choice.latin
        : ThemeScope.maybeOf(context)?.lyricsTransliteration ==
              LyricsTransliteration.always;
    return shows ? _latinOf(found) : null;
  }

  // Only the server's for now: "Przelicz na miejscu" isn't built.
  Lyrics? _latinOf(Lyrics? lyrics) {
    final themes = ThemeScope.maybeOf(context);
    return _offersLatin &&
            lyrics != null &&
            themes!.transliterationMethods.contains(
              TransliterationMethod.server,
            )
        ? latinLyrics(lyrics, themes.ukrainianTransliteration)
        : null;
  }

  /// Where the shift is kept: the recording playing, when the lyrics have synced lines.
  RecordingKey? _recording(Lyrics? found) =>
      found == null || found.synced.isEmpty || found.syncedHash == null
      ? null
      : PlayerScope.of(context).current?.recording;

  Widget _header(BuildContext context, AsyncSnapshot<Lyrics?> snapshot) {
    final palette = context.palette;
    final found = _found(snapshot);
    final recording = _recording(found);
    final offsets = LyricsOffsetsScope.maybeOf(context);
    final playing = widget.fullScreen ? PlayerScope.of(context).current : null;
    final inside = _entry == null ? null : _hit;
    final title = playing == null
        ? null
        : inside == null
        ? (
            raw: '${playing.artist} - ${playing.title}',
            title: playing.shownTitle(context),
            rawArtist: playing.artist,
            artist: playing.shownArtist(context),
          )
        : (
            raw: '${inside.artistLabel} - ${inside.title}',
            title: inside.shownTitle(context),
            rawArtist: inside.artistLabel,
            artist: inside.shownArtist(context),
          );
    return SizedBox(
      height: widget.fullScreen ? 56 : 40,
      child: Row(
        children: [
          if (widget.fullScreen)
            IconButton(
              tooltip: l10n.nowPlayingCollapse,
              icon: const ThemedIcon(Icons.keyboard_arrow_down, size: 32),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          Expanded(
            child: title != null
                ? Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CopyableName(
                        text: title.raw,
                        child: ScrollingText(
                          title.title,
                          style: const TextStyle(
                            fontSize: AppFontSize.listTitle,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      CopyableName(
                        text: title.rawArtist,
                        child: ScrollingText(
                          title.artist,
                          style: TextStyle(
                            fontSize: AppFontSize.listSubtitle,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  )
                : Text(
                    l10n.nowPlayingLyrics,
                    style: const TextStyle(
                      fontSize: AppFontSize.listTitle,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
          ),
          if (found != null && recording != null && offsets != null)
            _OffsetControls(
              offset: offsets.offsetOf(recording, found),
              onShift: (by) => offsets.shift(
                _hit!,
                recording,
                found,
                by,
                inside: _entry != null,
              ),
              onReset: () => offsets.set(
                _hit!,
                recording,
                found,
                Duration.zero,
                inside: _entry != null,
              ),
            ),
          if (_offersLatin && hasNonLatinLetters(found?.text))
            _latinButton(found!),
          if (!widget.fullScreen)
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: l10n.nowPlayingLyricsFullScreen,
              icon: const ThemedIcon(Icons.fullscreen),
              onPressed: _openFullScreen,
            ),
        ],
      ),
    );
  }

  Widget _latinButton(Lyrics found) {
    final themes = ThemeScope.maybeOf(context)!;
    final latin = _latinOf(found);
    final latinShown = _latinShown(found) != null;
    return IconButton(
      visualDensity: VisualDensity.compact,
      icon: const ThemedIcon(Icons.translate),
      color: latinShown ? context.palette.accent : null,
      tooltip: latinShown
          ? l10n.nowPlayingLyricsShowOriginal
          : l10n.nowPlayingLyricsTransliterate,
      onPressed: () {
        if (latin != null) {
          _latinChoice.value = (hit: _hit!, latin: !latinShown);
        } else if (themes.transliterationMethods.contains(
          TransliterationMethod.onDevice,
        )) {
          showWorkInProgress(context);
        } else {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(content: Text(l10n.nowPlayingLyricsNoLatin)),
            );
        }
      },
    );
  }

  Widget _body(BuildContext context, AsyncSnapshot<Lyrics?> snapshot) {
    final palette = context.palette;
    final player = PlayerScope.of(context);
    Widget note(String text, {Widget? action}) => Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ThemedIcon(
            Icons.lyrics_outlined,
            size: 48,
            color: palette.textSecondary,
          ),
          const SizedBox(height: 12),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: palette.textSecondary),
          ),
          if (action != null) ...[const SizedBox(height: 12), action],
        ],
      ),
    );
    if (_lyrics == null) {
      return note(
        _entry?.muted ?? false
            ? l10n.nowPlayingLyricsMuted
            : l10n.nowPlayingLyricsNoSongNow,
      );
    }
    if (snapshot.connectionState != ConnectionState.done) {
      return note(l10n.nowPlayingLyricsSearching);
    }
    if (snapshot.hasError) {
      return note(
        l10n.nowPlayingLyricsFailed,
        action: OutlinedButton.icon(
          icon: const ThemedIcon(Icons.refresh),
          label: Text(l10n.commonRetry),
          onPressed: () => setState(() {
            _lyrics = _finder.find(_hit!, servers: _servers);
          }),
        ),
      );
    }
    final found = snapshot.data;
    if (found == null) return note(l10n.nowPlayingLyricsNotFound);
    if (found.instrumental) return note(l10n.nowPlayingLyricsInstrumental);
    final latin = _latinShown(found);
    // A Latin text without the synced lines the original has stays unshown.
    final lyrics =
        latin != null && (latin.synced.isNotEmpty || found.synced.isEmpty)
        ? latin
        : found;
    final fontSize = widget.fullScreen
        ? AppFontSize.section * _scale
        : AppFontSize.listTitle;
    final physics = _pinch != null
        ? const NeverScrollableScrollPhysics()
        : null;
    if (lyrics.synced.isEmpty) {
      return SingleChildScrollView(
        physics: physics,
        child: Text(
          lyrics.plain!,
          style: TextStyle(fontSize: fontSize, height: 1.5),
        ),
      );
    }
    final recording = _recording(found);
    final songStart = _songStart;
    final songEnd = _songEnd;
    final shift = recording == null
        ? Duration.zero
        : LyricsOffsetsScope.maybeOf(context)?.offsetOf(recording, found) ??
              Duration.zero;
    final offset = songStart + shift;
    return LayoutBuilder(
      builder: (context, constraints) => StreamBuilder<Duration>(
        stream: player.position,
        initialData: player.currentPosition,
        builder: (context, position) {
          final at = position.data ?? Duration.zero;
          final current = lyrics.synced.lastIndexWhere(
            (line) => line.at + offset <= at,
          );
          _keepInView(current);
          // On the whole screen the first and last lines can come to its middle too.
          final margin = widget.fullScreen ? constraints.maxHeight * 0.4 : 0.0;
          return SingleChildScrollView(
            controller: _scroll,
            physics: physics,
            padding: EdgeInsets.symmetric(vertical: margin),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, line) in lyrics.synced.indexed)
                  GestureDetector(
                    key: _lineKeys.putIfAbsent(i, GlobalKey.new),
                    // Tapping a line jumps the song there, but never into the next one of a
                    // recording that cuts this one short.
                    onTap: songEnd != null && line.at + offset >= songEnd
                        ? null
                        : () => player.seek(
                            line.at + offset < songStart
                                ? songStart
                                : line.at + offset,
                          ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        vertical: widget.fullScreen ? 6 * _scale : 4,
                      ),
                      child: Text(
                        line.text.isEmpty ? '♪' : line.text,
                        style: TextStyle(
                          fontSize: fontSize,
                          fontWeight: i == current ? FontWeight.bold : null,
                          color: i == current
                              ? palette.textPrimary
                              : i < current
                              ? palette.textSecondary
                              : palette.textPrimary.withValues(alpha: 0.75),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _credit(BuildContext context, AsyncSnapshot<Lyrics?> snapshot) =>
      ScrollingText(
        snapshot.data == null
            ? l10n.nowPlayingLyricsCredit('MusicDatabase, LRCLIB')
            : l10n.nowPlayingLyricsCredit(snapshot.data!.source),
        style: TextStyle(
          fontSize: AppFontSize.badge,
          color: context.palette.textSecondary,
        ),
      );
}

/// −0,5 s · the shift · +0,5 s; a long press on the shift sets it back to none.
class _OffsetControls extends StatelessWidget {
  const _OffsetControls({
    required this.offset,
    required this.onShift,
    required this.onReset,
  });

  final Duration offset;
  final void Function(Duration by) onShift;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: l10n.nowPlayingLyricsEarlier,
          icon: const ThemedIcon(Icons.remove),
          onPressed: () => onShift(-LyricsOffsets.step),
        ),
        Semantics(
          hint: l10n.nowPlayingLyricsOffsetReset,
          child: GestureDetector(
            onLongPress: offset == Duration.zero ? null : onReset,
            child: Text(
              lyricsOffsetLabel(offset),
              style: TextStyle(
                fontSize: AppFontSize.small,
                color: offset == Duration.zero
                    ? palette.textSecondary
                    : palette.accent,
              ),
            ),
          ),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: l10n.nowPlayingLyricsLater,
          icon: const ThemedIcon(Icons.add),
          onPressed: () => onShift(LyricsOffsets.step),
        ),
      ],
    );
  }
}

/// The lyrics on the whole screen, over the full player.
class _LyricsScreen extends StatelessWidget {
  const _LyricsScreen({required this.latinChoice, this.controls, this.finder});

  final ValueNotifier<_LatinChoice?> latinChoice;
  final Widget? controls;
  final LyricsFinder? finder;

  @override
  Widget build(BuildContext context) {
    if (PlaybackQueueScope.of(context).current == null) {
      // Playback was cleared while this screen was open.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) Navigator.of(context).maybePop();
      });
    }
    // Read along with the song without the phone going dark (user's request).
    return KeepScreenOn(
      child: Scaffold(
        backgroundColor: context.palette.background,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 16, 8),
            child: LyricsPanel._fullScreen(
              latinChoice,
              fullScreenControls: controls,
              finder: finder,
            ),
          ),
        ),
      ),
    );
  }
}
