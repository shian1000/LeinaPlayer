import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app_name.dart';
import '../data/album_covers.dart';
import '../data/listening_stats.dart';
import '../data/listening_summary.dart';
import '../l10n.dart';
import '../screens/listening_stats_screen.dart' show hitOfStatsSong;
import 'common.dart';
import 'song_cover.dart';
import 'song_names.dart';
import 'summary_style.dart';

/// The boards of a year's or a season's [summary], after a music magazine: the cover, the
/// artists as collector's cards, the songs on a wall of covers, the albums and the sound.
/// Those with nothing to show are left out.
List<Widget> summaryBoards(ListeningSummary summary) => [
  _CoverBoard(summary),
  if (summary.stats.artists.any((a) => a.plays > 0)) _ArtistsBoard(summary),
  if (summary.stats.songs.any((s) => s.plays > 0)) _SongsBoard(summary),
  if (summary.stats.albums.any((a) => a.plays > 0)) _AlbumsBoard(summary),
  _SoundBoard(summary),
];

List<StatsEntry> _topArtists(ListeningSummary s) =>
    s.stats.artists.where((a) => a.plays > 0).take(5).toList();

/// "3 025".
String _count(int n) =>
    '$n'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => '\u00a0');

/// "225:50", hours and minutes.
String _clock(Duration d) =>
    '${d.inHours}:${'${d.inMinutes % 60}'.padLeft(2, '0')}';

String _range(ListeningSummary s) {
  String day(DateTime d) =>
      '${'${d.day}'.padLeft(2, '0')}.${'${d.month}'.padLeft(2, '0')}';
  final now = DateTime.now();
  final end = s.period.inProgress(now)
      ? now
      : s.period.to.subtract(const Duration(days: 1));
  final first = s.stats.firstPlay;
  final start = first != null && first.isAfter(s.period.from)
      ? first
      : s.period.from;
  return '${day(start)} – ${day(end)}';
}

String _artistName(BuildContext context, StatsEntry e) =>
    latinNamesOf(context, language: e.language).show(e.name, e.latin);

/// One board: its fixed size, a print's grain over it.
class _Board extends StatelessWidget {
  const _Board({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(
    size: summaryBoardSize,
    child: ClipRect(
      child: ColoredBox(
        color: SummaryColors.ink,
        child: Stack(
          children: [
            ...children,
            const Positioned.fill(
              child: IgnorePointer(child: CustomPaint(painter: _Grain())),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Grain extends CustomPainter {
  const _Grain();

  @override
  void paint(Canvas canvas, Size size) {
    final random = Random(7);
    for (final color in const [Color(0x14FFFFFF), Color(0x26000000)]) {
      canvas.drawPoints(
        ui.PointMode.points,
        [
          for (var i = 0; i < 3500; i++)
            Offset(
              random.nextDouble() * size.width,
              random.nextDouble() * size.height,
            ),
        ],
        Paint()
          ..color = color
          ..strokeWidth = 1,
      );
    }
  }

  @override
  bool shouldRepaint(_Grain old) => false;
}

/// A song's cover filling whatever box it's given.
class _Picture extends StatelessWidget {
  const _Picture(this.song);

  final StatsSong? song;

  @override
  Widget build(BuildContext context) => song == null
      ? const ColoredBox(color: SummaryColors.window)
      : ClipRect(
          child: FittedBox(
            fit: BoxFit.cover,
            child: SongCover(
              cover: CoverRequest.of(hitOfStatsSong(context, song!)),
              size: 360,
            ),
          ),
        );
}

/// [child] in one ink: grey, then multiplied by [color].
class _Duotone extends StatelessWidget {
  const _Duotone({required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => ColorFiltered(
    colorFilter: ColorFilter.mode(color, BlendMode.multiply),
    child: ColorFiltered(
      colorFilter: const ColorFilter.matrix([
        0.2126, 0.7152, 0.0722, 0, 0, //
        0.2126, 0.7152, 0.0722, 0, 0, //
        0.2126, 0.7152, 0.0722, 0, 0, //
        0, 0, 0, 1, 0,
      ]),
      child: child,
    ),
  );
}

/// A line of text made smaller to fit its width: a ScrollingText would be caught mid-way in
/// the saved picture.
class _Fit extends StatelessWidget {
  const _Fit(this.text, this.style, {this.alignment = Alignment.centerLeft});

  final String text;
  final TextStyle style;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: alignment,
      child: Text(text, style: style, maxLines: 1),
    ),
  );
}

/// "//etykieta_ … wartość".
class _Line extends StatelessWidget {
  const _Line(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 6),
    decoration: BoxDecoration(
      border: Border(
        top: BorderSide(color: SummaryColors.paper.withValues(alpha: 0.33)),
      ),
    ),
    child: Row(
      children: [
        Expanded(
          child: _Fit(
            '//${label.toUpperCase()}_',
            labelFont(11, color: SummaryColors.acid),
          ),
        ),
        const SizedBox(width: 8),
        Text(value, style: labelFont(11, weight: 700)),
      ],
    ),
  );
}

/// A note stuck on the board, slightly askew.
class _Sticker extends StatelessWidget {
  const _Sticker({
    required this.label,
    required this.value,
    this.detail,
    this.color = SummaryColors.paper,
    this.turns = 0.008,
  });

  final String label;
  final String value;
  final String? detail;
  final Color color;
  final double turns;

  @override
  Widget build(BuildContext context) => Transform.rotate(
    angle: turns * 2 * pi,
    child: Container(
      padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
      decoration: BoxDecoration(
        color: color,
        boxShadow: const [
          BoxShadow(
            color: Color(0x80000000),
            blurRadius: 14,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Fit(
            label.toUpperCase(),
            labelFont(8, color: SummaryColors.ink, weight: 700),
          ),
          _Fit(value, displayFont(24, color: SummaryColors.ink)),
          if (detail != null)
            _Fit(detail!, nameFont(12, color: SummaryColors.ink)),
        ],
      ),
    ),
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      _Fit(text.toUpperCase(), displayFont(38), alignment: Alignment.center);
}

class _CoverBoard extends StatelessWidget {
  const _CoverBoard(this.summary);

  final ListeningSummary summary;

  @override
  Widget build(BuildContext context) {
    final period = summary.period;
    final stats = summary.stats;
    final artist = _topArtists(summary).firstOrNull;
    final long = stats.listened.inHours >= 1;
    final amount = long ? stats.listened.inHours : stats.listened.inMinutes;
    final ink = labelFont(9, color: SummaryColors.ink, weight: 700);
    return _Board(
      children: [
        const Positioned(
          left: 0,
          top: 0,
          right: 0,
          height: 260,
          child: ColoredBox(color: SummaryColors.acid),
        ),
        Positioned(
          left: -50,
          right: -50,
          top: 100,
          height: 440,
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00000000), Color(0xFF000000)],
              stops: [0, 0.18],
            ).createShader(bounds),
            child: _Duotone(
              color: SummaryColors.acid,
              child: _Picture(artist?.song),
            ),
          ),
        ),
        const Positioned(
          left: 0,
          right: 0,
          top: 340,
          bottom: 0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x000B0A0C), SummaryColors.ink],
                stops: [0, 0.55],
              ),
            ),
          ),
        ),
        Positioned(
          left: 12,
          right: 12,
          top: 8,
          height: 86,
          child: _Fit(
            period.isYear ? period.yearLabel : period.title.toUpperCase(),
            displayFont(84, color: SummaryColors.ink),
          ),
        ),
        Positioned(
          left: 14,
          right: 14,
          top: 102,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 4),
            decoration: const BoxDecoration(
              border: Border.symmetric(
                horizontal: BorderSide(color: SummaryColors.ink, width: 1.5),
              ),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: SizedBox(
                width: 332,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(appName.toUpperCase(), style: ink),
                    Text(_range(summary), style: ink),
                    if (period.inProgress(DateTime.now()))
                      Text(
                        l10n.listeningSummaryBoardStillGoing.toUpperCase(),
                        style: ink,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 14,
          right: 14,
          bottom: 14,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (artist != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: SizedBox(
                    width: 180,
                    child: _Sticker(
                      label:
                          '${l10n.listeningSummaryBoardArtistNo1}  ×${artist.plays}',
                      value: _artistName(context, artist),
                      detail:
                          '${l10n.listeningSummaryBoardHoursLabel} ${_clock(artist.listened)}',
                    ),
                  ),
                ),
              Text(
                _count(amount),
                style: displayFont(46, color: SummaryColors.acid),
              ),
              _Fit(
                (long
                        ? l10n.listeningSummaryBoardHours(amount)
                        : l10n.listeningSummaryBoardMinutes(amount))
                    .toUpperCase(),
                displayFont(22),
              ),
              const SizedBox(height: 8),
              _Line(l10n.listeningSummaryBoardTime, _clock(stats.listened)),
              _Line(l10n.listeningSummaryBoardPlays, _count(stats.plays)),
              _Line(
                l10n.listeningSummaryBoardSongs,
                _count(stats.songs.where((s) => s.plays > 0).length),
              ),
              _Line(
                l10n.listeningSummaryBoardArtists,
                _count(stats.artists.where((a) => a.plays > 0).length),
              ),
              _Line(l10n.listeningSummaryBoardSkips, _count(summary.skips)),
              _Line(
                l10n.listeningSummaryBoardMusicDays,
                '${summary.musicDays} / ${summary.days}',
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ArtistsBoard extends StatelessWidget {
  const _ArtistsBoard(this.summary);

  final ListeningSummary summary;

  /// Each card's place and tilt (in turns): the first large on top, the others in pairs.
  static const _places = [
    (Rect.fromLTWH(92, 72, 176, 236), -0.008),
    (Rect.fromLTWH(24, 320, 148, 176), -0.012),
    (Rect.fromLTWH(188, 320, 148, 176), 0.012),
    (Rect.fromLTWH(34, 506, 134, 122), 0.008),
    (Rect.fromLTWH(192, 506, 134, 122), -0.008),
  ];

  @override
  Widget build(BuildContext context) {
    final artists = _topArtists(summary);
    return _Board(
      children: [
        Positioned.fill(
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
              sigmaX: 30,
              sigmaY: 30,
              tileMode: TileMode.clamp,
            ),
            child: _Picture(artists.first.song),
          ),
        ),
        const Positioned.fill(child: ColoredBox(color: Color(0x990B0A0C))),
        Positioned(
          left: 14,
          right: 14,
          top: 16,
          child: _Heading(l10n.listeningSummaryBoardArtists),
        ),
        for (final (i, artist) in artists.indexed)
          Positioned.fromRect(
            rect: _places[i].$1,
            child: Transform.rotate(
              angle: _places[i].$2 * 2 * pi,
              child: _Card(artist: artist, rank: i + 1),
            ),
          ),
      ],
    );
  }
}

/// An artist as a collector's card: a foil frame, their picture, their numbers.
class _Card extends StatelessWidget {
  const _Card({required this.artist, required this.rank});

  final StatsEntry artist;
  final int rank;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = box.maxWidth;
      // The two cards at the bottom are too low for a full-width picture.
      final low = box.maxHeight < 140;
      final picture = width * (low ? 0.36 : 0.64);
      final outer = BorderRadius.circular(10)
          .copyWith(topLeft: Radius.circular(width * 0.22));
      final small = labelFont(low ? 6.5 : 8);
      final big = labelFont(low ? 11 : 15, weight: 700);
      return Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          borderRadius: outer,
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: SummaryColors.foil,
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0xB3000000),
              blurRadius: 18,
              offset: Offset(0, 12),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(7)
              .copyWith(topLeft: Radius.circular(width * 0.22 - 3)),
          child: ColoredBox(
            color: const Color(0xFF17121F),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 7, 8, 6),
              child: Column(
                children: [
                  Stack(
                    children: [
                      Center(
                        child: Container(
                          width: picture,
                          height: picture,
                          foregroundDecoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: SummaryColors.paper,
                              width: 2,
                            ),
                          ),
                          child: ClipOval(child: _Picture(artist.song)),
                        ),
                      ),
                      Positioned(
                        right: 0,
                        top: 0,
                        child: Text(
                          '$rank'.padLeft(2, '0'),
                          style: displayFont(low ? 10 : 13),
                        ),
                      ),
                    ],
                  ),
                  Expanded(
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: _Fit(
                        _artistName(context, artist),
                        displayFont(rank == 1 ? 20 : (low ? 11 : 15)),
                      ),
                    ),
                  ),
                  const Divider(
                    color: SummaryColors.paper,
                    height: 7,
                    thickness: 1,
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _Fit(
                              l10n.listeningSummaryBoardPlays.toUpperCase(),
                              small,
                            ),
                            _Fit(_count(artist.plays), big),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _Fit(
                              l10n.listeningSummaryBoardHoursLabel
                                  .toUpperCase(),
                              small,
                              alignment: Alignment.centerRight,
                            ),
                            _Fit(
                              _clock(artist.listened),
                              big,
                              alignment: Alignment.centerRight,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// The covers of [songs] pasted over the whole board, repeated to fill it.
class _Wall extends StatelessWidget {
  const _Wall(this.songs);

  final List<StatsSong> songs;

  @override
  Widget build(BuildContext context) {
    final random = Random(4);
    double jitter(double by) => (random.nextDouble() - 0.5) * by;
    return Stack(
      children: [
        for (var i = 0; i < 24; i++)
          Positioned(
            left: (i % 4) * 95 - 12 + jitter(12),
            top: (i ~/ 4) * 108 - 4 + jitter(12),
            width: 104,
            height: 112,
            child: Transform.rotate(
              angle: jitter(0.2),
              child: _Picture(songs[i % songs.length]),
            ),
          ),
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xB312062A),
                  Color(0x8012062A),
                  Color(0xF20B0A0C),
                ],
                stops: [0, 0.4, 1],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SongsBoard extends StatelessWidget {
  const _SongsBoard(this.summary);

  final ListeningSummary summary;

  @override
  Widget build(BuildContext context) {
    final songs = summary.stats.songs.where((s) => s.plays > 0).toList();
    final top = songs.take(7).toList();
    final hours = summary.stats.hours;
    final peak = hours.indexOf(hours.reduce((a, b) => a > b ? a : b));
    final record = summary.recordDay;
    final finished = summary.finished;
    return _Board(
      children: [
        Positioned.fill(child: _Wall(songs.take(24).toList())),
        Positioned(
          left: 16,
          right: 16,
          top: 20,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$peak:00',
                style: displayFont(78).copyWith(
                  shadows: const [
                    Shadow(color: SummaryColors.neon, blurRadius: 8),
                    Shadow(color: SummaryColors.neon, blurRadius: 24),
                  ],
                ),
              ),
              ColoredBox(
                color: SummaryColors.ink,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  child: Text(
                    l10n.listeningSummaryBoardPeakHour.toUpperCase(),
                    style: labelFont(11, weight: 700),
                  ),
                ),
              ),
            ],
          ),
        ),
        Positioned(
          left: 18,
          right: 18,
          top: 172,
          child: Transform.rotate(
            angle: -0.02,
            child: Container(
              decoration: BoxDecoration(
                color: SummaryColors.window,
                border: Border.all(color: SummaryColors.violet),
                boxShadow: const [
                  BoxShadow(color: Color(0x998F63FF), blurRadius: 20),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    color: SummaryColors.violet,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          l10n.listeningSummaryBoardTopSongsFile.toUpperCase(),
                          style: labelFont(
                            10,
                            color: SummaryColors.ink,
                            weight: 700,
                          ),
                        ),
                        Text(
                          '_ □ ×',
                          style: labelFont(10, color: SummaryColors.ink),
                        ),
                      ],
                    ),
                  ),
                  for (final (i, song) in top.indexed)
                    _SongLine(song: song, rank: i + 1),
                ],
              ),
            ),
          ),
        ),
        if (record != null)
          Positioned(
            left: 22,
            bottom: 18,
            width: 160,
            child: _Sticker(
              label: l10n.listeningSummaryBoardRecordDay(
                dayMonthLabel(record.day),
              ),
              value: _clock(record.listened),
              color: SummaryColors.acid,
              turns: -0.008,
            ),
          ),
        if (finished != null)
          Positioned(
            right: 20,
            bottom: 12,
            width: 138,
            child: _Sticker(
              label: l10n.listeningSummaryBoardFinished,
              value: '${(finished * 100).round()}%',
            ),
          ),
      ],
    );
  }
}

class _SongLine extends StatelessWidget {
  const _SongLine({required this.song, required this.rank});

  final StatsSong song;
  final int rank;

  @override
  Widget build(BuildContext context) {
    final hit = hitOfStatsSong(context, song);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            child: Text(
              '$rank'.padLeft(2, '0'),
              style: displayFont(12, color: SummaryColors.violet),
            ),
          ),
          SizedBox.square(dimension: 36, child: _Picture(song)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hit.shownTitle(context),
                  style: nameFont(13),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  hit.shownArtist(context),
                  style: nameFont(
                    10.5,
                    weight: 400,
                    color: SummaryColors.paper.withValues(alpha: 0.7),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Text('×${song.plays}', style: displayFont(12)),
        ],
      ),
    );
  }
}

class _AlbumsBoard extends StatelessWidget {
  const _AlbumsBoard(this.summary);

  final ListeningSummary summary;

  @override
  Widget build(BuildContext context) {
    final albums = summary.stats.albums
        .where((a) => a.plays > 0)
        .take(5)
        .toList();
    String name(StatsEntry e) =>
        latinNamesOf(context, language: e.language).showTitle(e.name, e.latin);
    // The album's artist as its songs' rows show them, with the Latin form.
    String? artistOf(StatsEntry e) => e.song == null
        ? e.detail
        : hitOfStatsSong(context, e.song!).shownArtist(context);
    final first = albums.first;
    return _Board(
      children: [
        const Positioned.fill(child: ColoredBox(color: SummaryColors.paper)),
        Positioned(
          left: 14,
          right: 14,
          top: 16,
          child: _Fit(
            l10n.listeningSummaryBoardAlbums.toUpperCase(),
            displayFont(52, color: SummaryColors.ink),
          ),
        ),
        Positioned(
          left: 40,
          top: 92,
          width: 280,
          height: 280,
          child: Transform.rotate(
            angle: -0.035,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                boxShadow: [
                  BoxShadow(
                    color: Color(0x660B0A0C),
                    blurRadius: 22,
                    offset: Offset(0, 14),
                  ),
                ],
              ),
              child: _Picture(first.song),
            ),
          ),
        ),
        Positioned(
          right: 14,
          top: 346,
          width: 220,
          child: _Sticker(
            label: '01  ×${first.plays}',
            value: name(first),
            detail: artistOf(first),
            color: SummaryColors.acid,
          ),
        ),
        Positioned(
          left: 14,
          right: 14,
          bottom: 14,
          child: Column(
            children: [
              for (final (i, album) in albums.indexed.skip(1))
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: SummaryColors.ink)),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 28,
                        child: Text(
                          '0${i + 1}',
                          style: displayFont(12, color: SummaryColors.ink),
                        ),
                      ),
                      SizedBox.square(
                        dimension: 40,
                        child: _Picture(album.song),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          children: [
                            _Fit(
                              name(album),
                              nameFont(14, color: SummaryColors.ink),
                            ),
                            if (artistOf(album) case final artist?)
                              _Fit(
                                artist,
                                nameFont(
                                  11,
                                  color: SummaryColors.ink,
                                  weight: 400,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '×${album.plays}',
                        style: displayFont(12, color: SummaryColors.ink),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// What kind of music it was and when: decade, language, country, months, hours, new artists.
class _SoundBoard extends StatelessWidget {
  const _SoundBoard(this.summary);

  final ListeningSummary summary;

  @override
  Widget build(BuildContext context) {
    final stats = summary.stats;
    final newArtists = summary.newArtists ?? const <StatsEntry>[];
    final top = [
      if (stats.decades.firstOrNull case final d?)
        (l10n.listeningSummaryScreenDecade, d),
      if (stats.languages.firstOrNull case final l?)
        (l10n.listeningSummaryScreenLanguage, l),
      if (stats.countries.firstOrNull case final c?)
        (l10n.listeningSummaryScreenCountry, c),
    ];
    Widget section(String text) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: _Fit(
        '//${text.toUpperCase()}_',
        labelFont(11, color: SummaryColors.acid, weight: 700),
      ),
    );
    return _Board(
      children: [
        Positioned(
          left: 14,
          right: 14,
          top: 16,
          child: _Heading(l10n.listeningSummaryBoardSound),
        ),
        Positioned(
          left: 18,
          right: 18,
          top: 68,
          bottom: 10,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (label, entry) in top) ...[
                section(label),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(child: _Fit(entry.name, displayFont(22))),
                    const SizedBox(width: 8),
                    Text(
                      '${_percent(entry.listened, stats.listened)}%',
                      style: labelFont(14, weight: 700),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                LinearProgressIndicator(
                  value: _percent(entry.listened, stats.listened) / 100,
                  minHeight: 6,
                  color: SummaryColors.acid,
                  backgroundColor: SummaryColors.paper.withValues(alpha: 0.15),
                ),
              ],
              if (summary.months.length > 1) ...[
                section(l10n.listeningSummaryBoardMonths),
                _Bars(
                  [for (final m in summary.months) m.listened],
                  labels: [
                    for (final m in summary.months)
                      l10n.listeningChartsMonthShort('${m.month.month}'),
                  ],
                ),
              ],
              section(l10n.listeningSummaryBoardTimesOfDay),
              _Bars(
                stats.hours,
                labels: [for (var h = 0; h < 24; h++) h % 6 == 0 ? '$h' : ''],
              ),
              if (newArtists.isNotEmpty) ...[
                section(
                  '${l10n.listeningSummaryBoardDiscoveries}: ${newArtists.length}',
                ),
                for (final artist in newArtists.take(3))
                  Row(
                    children: [
                      Expanded(
                        child: _Fit(_artistName(context, artist), nameFont(14)),
                      ),
                      const SizedBox(width: 8),
                      Text('×${artist.plays}', style: labelFont(11)),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  static int _percent(Duration part, Duration whole) =>
      (part.inMilliseconds * 100 / whole.inMilliseconds).round();
}

/// Thin columns, the highest in the accent.
class _Bars extends StatelessWidget {
  const _Bars(this.values, {required this.labels});

  final List<Duration> values;
  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    final most = values.fold(Duration.zero, (a, b) => a > b ? a : b);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final (i, value) in values.indexed)
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  height: most == Duration.zero
                      ? 1
                      : max(1, 40 * value.inSeconds / most.inSeconds),
                  margin: const EdgeInsets.symmetric(horizontal: 1),
                  color: value == most
                      ? SummaryColors.acid
                      : SummaryColors.paper.withValues(alpha: 0.4),
                ),
                const SizedBox(height: 2),
                Text(
                  labels[i],
                  style: labelFont(8),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.visible,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
