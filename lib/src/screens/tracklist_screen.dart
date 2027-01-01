import 'package:flutter/material.dart';

import '../data/account.dart';
import '../data/combined_search.dart';
import '../data/recording_tracklists.dart';
import '../data/recordings.dart';
import '../data/song_catalog.dart';
import '../l10n.dart';
import '../playback/player_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/themed_icon.dart';
import '../widgets/tracklist_card.dart';

/// "Utwory w nagraniu": which songs a long recording holds and where each starts — pasted as a
/// list with times, or added one by one from the position playing. Every change is kept at
/// once; MusicDatabase gets the list when the screen closes.
class TracklistScreen extends StatefulWidget {
  const TracklistScreen({
    super.key,
    required this.hit,
    required this.recording,
    required this.tracklists,
    this.controls,
  });

  /// The compilation.
  final SearchHit hit;
  final RecordingKey recording;
  final RecordingTracklists tracklists;

  /// The player's seek bar and buttons, for finding where a song starts.
  final Widget? controls;

  @override
  State<TracklistScreen> createState() => _TracklistScreenState();
}

class _TracklistScreenState extends State<TracklistScreen> {
  bool _changed = false;
  bool _recognising = false;

  /// The recording's length, kept while it's in the player: another song may play later.
  Duration? _duration;

  List<TracklistEntry> get _entries =>
      widget.tracklists.tracklistOf(widget.recording)?.entries ?? const [];

  @override
  void dispose() {
    if (_changed) {
      widget.tracklists.report(
        widget.hit,
        widget.recording,
        duration: _duration,
      );
    }
    super.dispose();
  }

  Future<void> _set(List<TracklistEntry> entries) {
    _changed = true;
    return widget.tracklists.set(widget.recording, RecordingTracklist(entries));
  }

  /// [entries] with their music.db songs, looked up off the main isolate (the first lookup
  /// takes seconds).
  Future<List<TracklistEntry>> _recognised(List<TracklistEntry> entries) async {
    final catalog = SongCatalogScope.of(context);
    int? songIdOf(String title, String artist) =>
        catalog.findByName(title: title, artist: artist, orLater: true)?.id;
    setState(() => _recognising = true);
    try {
      for (final e in entries) {
        if (e.artist case final artist?) {
          songIdOf(e.title, artist);
          songIdOf(artist, e.title);
        }
      }
      await catalog.namesLookedUp();
      return recogniseTracklist(entries, songIdOf);
    } finally {
      if (mounted) setState(() => _recognising = false);
    }
  }

  Future<void> _paste() async {
    final messenger = ScaffoldMessenger.of(context);
    final text = await showDialog<String>(
      context: context,
      builder: (_) => const _PasteDialog(),
    );
    if (text == null || !mounted) return;
    final parsed = parseTracklist(text);
    if (parsed.isEmpty) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.tracklistNothingRead)),
      );
      return;
    }
    if (_entries.isNotEmpty &&
        !await confirmDialog(
          context,
          title: l10n.tracklistReplaceTitle,
          text: l10n.tracklistReplaceText(_entries.length, parsed.length),
          yes: l10n.tracklistReplace,
        )) {
      return;
    }
    if (!mounted) return;
    await _set(await _recognised(parsed));
  }

  Future<void> _edit(TracklistEntry entry, {bool added = false}) async {
    final edited = await showDialog<_Edited>(
      context: context,
      builder: (_) => _EntryDialog(entry: entry, added: added),
    );
    if (edited == null || !mounted) return;
    final rest = [
      for (final e in _entries)
        if (added || e != entry) e,
    ];
    final changed = edited.entry;
    await _set(
      changed == null
          ? rest
          : [
              ...rest,
              ...await _recognised([changed]),
            ],
    );
  }

  Future<void> _clear() async {
    if (await confirmDialog(
      context,
      title: l10n.tracklistClearTitle,
      text: l10n.tracklistClearText,
      yes: l10n.commonDelete,
    )) {
      await _set(const []);
    }
  }

  String get _whereKept {
    if (widget.recording.$1 == RecordingSource.file) {
      return l10n.tracklistPhoneOnly;
    }
    final allowed =
        AccountScope.maybeOf(context)
            ?.hasPermission(Account.editRecordingTrims) ??
        false;
    if (!allowed) return l10n.tracklistNoPermission;
    final known = RecordingTracklistReport.of(
      widget.hit,
      widget.recording,
      RecordingTracklist.none,
      additionalVideos: SongCatalogScope.of(context).additionalVideos,
      at: DateTime.now(),
    );
    return known == null ? l10n.tracklistNotSent : l10n.tracklistSent;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final player = PlayerScope.of(context);
    final loaded = player.current?.recording == widget.recording;
    if (loaded) _duration = player.duration ?? _duration;
    final note = TextStyle(
      color: palette.textSecondary,
      fontSize: AppFontSize.small,
    );
    return ListenableBuilder(
      listenable: widget.tracklists,
      builder: (context, _) {
        final list = widget.tracklists.tracklistOf(widget.recording);
        final entries = list?.entries ?? const <TracklistEntry>[];
        final hits = list == null
            ? const <SearchHit>[]
            : tracklistHits(context, widget.recording, list);
        return Scaffold(
          appBar: AppBar(
            backgroundColor: palette.surface,
            title: Text(l10n.tracklistTitle),
            actions: [
              if (entries.isNotEmpty)
                IconButton(
                  tooltip: l10n.tracklistClearTitle,
                  icon: const ThemedIcon(Icons.delete_outline),
                  onPressed: _clear,
                ),
            ],
          ),
          bottomNavigationBar: switch (widget.controls) {
            final controls? => Material(
              color: palette.surface,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 16, 8),
                  child: controls,
                ),
              ),
            ),
            null => null,
          },
          body: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CopyableName(
                      text: widget.hit.title,
                      child: Text(
                        widget.hit.title,
                        style: const TextStyle(
                          fontSize: AppFontSize.listTitle,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(l10n.tracklistHint, style: note),
                    const SizedBox(height: 4),
                    Text(_whereKept, style: note),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton(
                          onPressed: _recognising ? null : _paste,
                          child: Text(l10n.tracklistPaste),
                        ),
                        OutlinedButton(
                          onPressed: !loaded || _recognising
                              ? null
                              : () => _edit(
                                  TracklistEntry(
                                    start: Duration(
                                      seconds: player.currentPosition.inSeconds,
                                    ),
                                    title: '',
                                  ),
                                  added: true,
                                ),
                          child: Text(l10n.tracklistAddHere),
                        ),
                      ],
                    ),
                    if (_recognising)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(l10n.tracklistRecognising, style: note),
                      ),
                  ],
                ),
              ),
              for (final (i, entry) in entries.indexed)
                TracklistRow(
                  entry: entry,
                  hit: hits[i],
                  onTap: () => _edit(entry),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _PasteDialog extends StatefulWidget {
  const _PasteDialog();

  @override
  State<_PasteDialog> createState() => _PasteDialogState();
}

class _PasteDialogState extends State<_PasteDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(l10n.tracklistPaste),
    content: TextField(
      controller: _text,
      autofocus: true,
      autocorrect: false,
      enableSuggestions: false,
      minLines: 5,
      maxLines: 10,
      decoration: InputDecoration(
        hintText: '0:20 Nirvana - In Bloom\n4:38 Pearl Jam - Even Flow',
        helperText: l10n.tracklistPasteHelp,
        helperMaxLines: 3,
        border: const OutlineInputBorder(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(l10n.commonCancel),
      ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(_text.text),
        child: Text(l10n.commonAdd),
      ),
    ],
  );
}

/// What the entry became; `entry` is `null` when it was deleted.
typedef _Edited = ({TracklistEntry? entry});

class _EntryDialog extends StatefulWidget {
  const _EntryDialog({required this.entry, required this.added});

  final TracklistEntry entry;
  final bool added;

  @override
  State<_EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<_EntryDialog> {
  late final _start = TextEditingController(
    text: formatTracklistTime(widget.entry.start),
  );
  late final _artist = TextEditingController(text: widget.entry.artist);
  late final _title = TextEditingController(text: widget.entry.title);
  late bool _muted = widget.entry.muted;

  @override
  void dispose() {
    _start.dispose();
    _artist.dispose();
    _title.dispose();
    super.dispose();
  }

  void _save() {
    final start = parseTracklistTime(_start.text);
    final title = _title.text.trim();
    if (start == null || title.isEmpty) return;
    final artist = _artist.text.trim();
    final old = widget.entry;
    final sameSong = title == old.title && artist == (old.artist ?? '');
    Navigator.of(context).pop<_Edited>((
      entry: TracklistEntry(
        start: start,
        title: title,
        artist: artist.isEmpty ? null : artist,
        songId: sameSong ? old.songId : null,
        muted: _muted,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.added ? l10n.tracklistAddHere : l10n.tracklistEditTitle),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (controller, label) in [
            (_start, l10n.tracklistStart),
            (_artist, l10n.songInfoSectionArtist),
            (_title, l10n.songInfoLabelTitle),
          ])
            TextField(
              controller: controller,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: label,
                errorText:
                    controller == _start &&
                        parseTracklistTime(_start.text) == null
                    ? l10n.tracklistBadTime
                    : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.tracklistMutedSwitch),
            value: _muted,
            onChanged: (on) => setState(() => _muted = on),
          ),
        ],
      ),
    ),
    actions: [
      if (!widget.added)
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop<_Edited>(const (entry: null)),
          child: Text(l10n.commonDelete),
        ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(l10n.commonCancel),
      ),
      TextButton(
        onPressed:
            parseTracklistTime(_start.text) == null ||
                _title.text.trim().isEmpty
            ? null
            : _save,
        child: Text(l10n.commonSave),
      ),
    ],
  );
}
