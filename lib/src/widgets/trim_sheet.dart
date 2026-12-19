import 'dart:async';

import 'package:flutter/material.dart';

import '../data/account.dart';
import '../data/combined_search.dart';
import '../data/recording_trims.dart';
import '../data/recordings.dart';
import '../data/song_catalog.dart';
import '../l10n.dart';
import '../playback/player_controller.dart';
import '../theme.dart';
import 'lcd_display.dart';
import 'menu_sheet.dart';
import 'scrolling_text.dart';
import 'themed_icon.dart';
import 'trimmed_track.dart';

/// "Ustaw początek i koniec" in the full player's ⋮ menu, with the trim when there is one;
/// `null` with nothing loaded in the player.
MenuSheetEntry? trimEntry(BuildContext context, SearchHit hit) {
  final player = PlayerScope.maybeOf(context);
  final trims = RecordingTrimsScope.maybeOf(context);
  final recording = player?.current?.recording;
  if (player == null || trims == null || recording == null) return null;
  final trim = trims.trimOf(recording);
  return MenuSheetEntry(
    Icons.content_cut,
    trim.isEmpty
        ? l10n.trimSheetTitle
        : l10n.trimSheetEntryOn(recordingTrimLabel(trim)),
    onTap: () => showTrimSheet(context, hit),
  );
}

/// Where the music of the recording playing starts and ends: set from the playing position,
/// moved by half seconds, heard back; saved on the phone and sent to MusicDatabase.
Future<void> showTrimSheet(BuildContext context, SearchHit hit) async {
  final player = PlayerScope.of(context);
  final trims = RecordingTrimsScope.maybeOf(context);
  final recording = player.current?.recording;
  if (trims == null || recording == null) return;
  final catalog = SongCatalogScope.maybeOf(context);
  final allowed =
      AccountScope.maybeOf(context)
          ?.hasPermission(Account.editRecordingTrims) ??
      false;
  final known =
      RecordingTrimReport.of((
        hit: hit,
        recording: recording,
        trim: RecordingTrim.none,
        duration: null,
        at: DateTime.now(),
      ), additionalVideos: catalog?.additionalVideos ?? const {}) !=
      null;
  await showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (_) => _TrimSheet(
      player: player,
      trims: trims,
      hit: hit,
      recording: recording,
      sent: allowed && known,
      allowed: allowed,
    ),
  );
}

class _TrimSheet extends StatefulWidget {
  const _TrimSheet({
    required this.player,
    required this.trims,
    required this.hit,
    required this.recording,
    required this.sent,
    required this.allowed,
  });

  final PlayerController player;
  final RecordingTrims trims;
  final SearchHit hit;
  final RecordingKey recording;

  /// MusicDatabase hears of the trim (it knows the recording).
  final bool sent;

  /// The account may send trims (MusicDatabase's `edit_recording_trims`).
  final bool allowed;

  @override
  State<_TrimSheet> createState() => _TrimSheetState();
}

class _TrimSheetState extends State<_TrimSheet> {
  late final RecordingTrim _saved = widget.trims.trimOf(widget.recording);
  late Duration? _start = _saved.start;
  late Duration? _end = _saved.end;
  double? _dragMs;

  /// Hearing the end back: the music pauses here.
  Duration? _stopAt;
  late final StreamSubscription<Duration> _positions;

  static const _heardBefore = Duration(seconds: 4);

  PlayerController get _player => widget.player;

  @override
  void initState() {
    super.initState();
    // Played whole while it's set, so a start or end can be moved out into what's cut.
    _player.editingTrim = true;
    _player.addListener(_songChanged);
    _positions = _player.positionChanges.listen(_moved);
  }

  @override
  void dispose() {
    _positions.cancel();
    _player.removeListener(_songChanged);
    _player.editingTrim = false;
    super.dispose();
  }

  /// Closing already: the player notifies many times while a song changes, and each pop
  /// more would close what's under the sheet (a black screen).
  bool _closing = false;

  void _songChanged() {
    if (_closing || _player.current?.recording == widget.recording) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _closeSheet(ModalRoute.of(context));
    });
  }

  /// Closes this sheet's own [route] — never what's under it — if nothing closed it already
  /// (dragged down while the song changed: a bare `pop` then found no route, "Bad state: No
  /// element", or popped the screen below).
  static void _closeSheet(ModalRoute<Object?>? route) {
    final navigator = route?.navigator;
    if (route == null || navigator == null || !route.isActive) return;
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  void _moved(Duration position) {
    final stop = _stopAt;
    if (stop == null || position < stop) return;
    _stopAt = null;
    if (_player.playing) unawaited(_player.togglePlay());
  }

  Duration get _total => _player.duration ?? Duration.zero;

  RecordingTrim get _draft => RecordingTrim(start: _start, end: _end);

  bool get _valid =>
      _start == null || _end == null || _end! > _start! + RecordingTrims.step;

  Duration _clamped(Duration at) {
    if (at < Duration.zero) return Duration.zero;
    final total = _total;
    return total > Duration.zero && at > total ? total : at;
  }

  /// The position playing, to a tenth of a second.
  Duration get _here => Duration(
    milliseconds: (_player.currentPosition.inMilliseconds / 100).round() * 100,
  );

  Future<void> _hear(Duration from, {Duration? stopAt}) async {
    _stopAt = stopAt;
    await _player.seek(_clamped(from));
    if (!_player.playing) await _player.togglePlay();
  }

  Future<void> _save() async {
    final draft = _draft;
    final route = ModalRoute.of(context);
    if (draft != _saved) {
      await widget.trims.set(widget.recording, draft);
      await widget.trims.report(
        widget.hit,
        widget.recording,
        duration: _player.duration,
      );
    }
    if (_closing) return;
    _closing = true;
    _closeSheet(route);
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    _closeSheet(ModalRoute.of(context));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final secondary = TextStyle(
      color: palette.textSecondary,
      fontSize: AppFontSize.small,
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
        child: ListenableBuilder(
          listenable: _player,
          builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.trimSheetTitle,
                style: const TextStyle(
                  fontSize: AppFontSize.listTitle,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              Text(l10n.trimSheetHint, style: secondary),
              const SizedBox(height: 4),
              Text(
                widget.recording.$1 == RecordingSource.file
                    ? l10n.trimSheetPhoneOnly
                    : !widget.allowed
                    ? l10n.trimSheetNoPermission
                    : widget.sent
                    ? l10n.trimSheetSent
                    : l10n.trimSheetNotSent,
                style: secondary,
              ),
              if (widget.trims.serverTrimOf(widget.recording) != null)
                Text(l10n.trimSheetFromMusicDatabase, style: secondary),
              const SizedBox(height: 8),
              _bar(palette),
              _row(
                label: l10n.trimSheetStart,
                value: _start == null
                    ? l10n.trimSheetFromBeginning
                    : formatTrimTime(_start!),
                set: (at) => setState(() => _start = at),
                current: _start ?? Duration.zero,
                hear: () => _hear(_start ?? Duration.zero),
                cleared: _start == null,
              ),
              _row(
                label: l10n.trimSheetEnd,
                value: _end == null
                    ? l10n.trimSheetToEnd
                    : formatTrimTime(_end!),
                set: (at) => setState(() => _end = at),
                current: _end ?? _total,
                hear: () {
                  final end = _end ?? _total;
                  final from = end - _heardBefore;
                  return _hear(
                    from > (_start ?? Duration.zero)
                        ? from
                        : _start ?? Duration.zero,
                    stopAt: _end,
                  );
                },
                cleared: _end == null,
              ),
              if (!_valid)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    l10n.trimSheetEndBeforeStart,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: AppFontSize.small,
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  TextButton(
                    onPressed: _start == null && _end == null
                        ? null
                        : () => setState(() => _start = _end = null),
                    child: Text(l10n.trimSheetClearAll),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _close,
                    child: Text(l10n.trimSheetCancel),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _valid ? _save : null,
                    child: Text(l10n.trimSheetSave),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bar(AppPalette palette) {
    final total = _total;
    return StreamBuilder<Duration>(
      stream: _player.position,
      initialData: _player.currentPosition,
      builder: (context, snapshot) {
        final maxMs = total.inMilliseconds > 0
            ? total.inMilliseconds.toDouble()
            : 1.0;
        final positionMs =
            _dragMs ??
            (snapshot.data?.inMilliseconds.toDouble() ?? 0).clamp(0.0, maxMs);
        final theme = SliderTheme.of(context);
        return Column(
          children: [
            SliderTheme(
              data: theme.copyWith(
                trackShape: TrimmedTrackShape(
                  inner:
                      theme.trackShape ?? const RoundedRectSliderTrackShape(),
                  trim: _draft.within(total),
                  total: total,
                  cutColor: trimCutColor(palette),
                ),
              ),
              child: Slider(
                value: positionMs,
                max: maxMs,
                onChanged: total == Duration.zero
                    ? null
                    : (v) => setState(() => _dragMs = v),
                onChangeEnd: (v) {
                  _stopAt = null;
                  _player.seek(Duration(milliseconds: v.round()));
                  setState(() => _dragMs = null);
                },
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  formatTrimTime(
                    Duration(milliseconds: (positionMs / 100).round() * 100),
                  ),
                  style: TextStyle(
                    fontSize: AppFontSize.caption,
                    color: palette.textSecondary,
                  ),
                ),
                Text(
                  formatPlayerTime(total),
                  style: TextStyle(
                    fontSize: AppFontSize.caption,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _row({
    required String label,
    required String value,
    required void Function(Duration? at) set,
    required Duration current,
    required Future<void> Function() hear,
    required bool cleared,
  }) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ScrollingText(
            l10n.trimSheetPoint(label, value),
            style: TextStyle(
              color: palette.textPrimary,
              fontSize: AppFontSize.body,
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                tooltip: l10n.trimSheetEarlier,
                icon: const ThemedIcon(Icons.remove),
                onPressed: () => set(_clamped(current - RecordingTrims.step)),
              ),
              IconButton(
                tooltip: l10n.trimSheetLater,
                icon: const ThemedIcon(Icons.add),
                onPressed: () => set(_clamped(current + RecordingTrims.step)),
              ),
              TextButton(
                onPressed: () => set(_here),
                child: Text(l10n.trimSheetHere),
              ),
              IconButton(
                tooltip: l10n.trimSheetHear,
                icon: const ThemedIcon(Icons.hearing),
                onPressed: hear,
              ),
              IconButton(
                tooltip: l10n.trimSheetClear,
                icon: const ThemedIcon(Icons.close),
                onPressed: cleared ? null : () => set(null),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
