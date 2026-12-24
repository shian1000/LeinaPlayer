import '../l10n.dart';
import 'listening_log.dart';
import 'listening_stats.dart';
import 'song_catalog.dart';

enum Season {
  spring(3),
  summer(6),
  autumn(9),
  winter(12);

  const Season(this.firstMonth);

  /// Meteorological seasons: whole months, so a summary starts on the 1st.
  final int firstMonth;

  static Season of(DateTime at) => switch (at.month) {
    3 || 4 || 5 => spring,
    6 || 7 || 8 => summer,
    9 || 10 || 11 => autumn,
    _ => winter,
  };
}

/// A span a summary covers (like Spotify Wrapped, but also per season): a calendar year or a
/// season.
class SummaryPeriod {
  const SummaryPeriod._(this.from, this.to, this.season);

  factory SummaryPeriod.year(int year) =>
      SummaryPeriod._(DateTime(year), DateTime(year + 1), null);

  /// The season [at] is in; winter runs from December into the next year.
  factory SummaryPeriod.seasonOf(DateTime at) {
    final season = Season.of(at);
    final year = at.month <= 2 ? at.year - 1 : at.year;
    final from = DateTime(year, season.firstMonth);
    return SummaryPeriod._(from, DateTime(year, season.firstMonth + 3), season);
  }

  final DateTime from;

  /// The first moment after it.
  final DateTime to;

  /// `null` for a year.
  final Season? season;

  bool get isYear => season == null;

  /// "2026", or "2025/26" for a winter.
  String get yearLabel => season == Season.winter
      ? '${from.year}/${'${(from.year + 1) % 100}'.padLeft(2, '0')}'
      : '${from.year}';

  /// "Rok 2026", "Lato 2026", "Zima 2025/26".
  String get title => switch (season) {
    null => l10n.listeningSummaryYear(yearLabel),
    Season.spring => l10n.listeningSummarySpring(yearLabel),
    Season.summer => l10n.listeningSummarySummer(yearLabel),
    Season.autumn => l10n.listeningSummaryAutumn(yearLabel),
    Season.winter => l10n.listeningSummaryWinter(yearLabel),
  };

  /// "Twój rok 2026", "Twoje lato 2026".
  String get yourTitle => switch (season) {
    null => l10n.listeningSummaryYourYear(yearLabel),
    Season.spring => l10n.listeningSummaryYourSpring(yearLabel),
    Season.summer => l10n.listeningSummaryYourSummer(yearLabel),
    Season.autumn => l10n.listeningSummaryYourAutumn(yearLabel),
    Season.winter => l10n.listeningSummaryYourWinter(yearLabel),
  };

  bool contains(DateTime at) => !at.isBefore(from) && at.isBefore(to);

  /// Still going on at [now]: summed up so far.
  bool inProgress(DateTime now) => now.isBefore(to);

  /// The periods [listens] have plays in, newest first: each year, then its seasons, newest
  /// first.
  static List<SummaryPeriod> available(Iterable<Listen> listens) {
    final periods = <SummaryPeriod>{};
    for (final listen in listens) {
      if (listen.listened < ListeningStats.playThreshold) continue;
      periods
        ..add(SummaryPeriod.year(listen.startedAt.year))
        ..add(SummaryPeriod.seasonOf(listen.startedAt));
    }
    // A year before the seasons that end in it.
    return periods.toList()..sort(
      (a, b) => a.to != b.to
          ? b.to.compareTo(a.to)
          : (a.isYear ? 0 : 1) - (b.isYear ? 0 : 1),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SummaryPeriod && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

/// What a year or a season's summary shows ("Twoje lato 2026"): the stats of its plays, how
/// the listening went month by month, and the artists first heard in it.
class ListeningSummary {
  ListeningSummary._(
    this.period,
    this.stats,
    this.months,
    this.newArtists, {
    required this.skips,
    required this.finished,
    required this.musicDays,
    required this.days,
    required this.recordDay,
  });

  /// [listens] are every play (oldest first): the ones before [period] tell which artists are
  /// new in it.
  factory ListeningSummary.of(
    List<Listen> listens,
    SummaryPeriod period, {
    CatalogSong? Function(int id)? song,
    DateTime? now,
  }) {
    final inside = [
      for (final l in listens)
        if (period.contains(l.startedAt)) l,
    ];
    final stats = ListeningStats.of(inside, song: song);
    final months = <DateTime, Duration>{
      for (
        var m = period.from;
        m.isBefore(period.to);
        m = DateTime(m.year, m.month + 1)
      )
        m: Duration.zero,
    };
    for (final l in inside) {
      final m = DateTime(l.startedAt.year, l.startedAt.month);
      months[m] = months[m]! + l.listened;
    }
    final before = [
      for (final l in listens)
        if (l.startedAt.isBefore(period.from) &&
            l.listened >= ListeningStats.playThreshold)
          l,
    ];
    List<StatsEntry>? newArtists;
    // With no plays before it, every artist would be new.
    if (before.isNotEmpty) {
      final known = {
        for (final l in before)
          for (final name in IdentifiedListen.of(l, song).artists)
            IdentifiedListen.artistKey(name),
      };
      newArtists = [
        for (final a in stats.artists)
          if (a.plays > 0 &&
              !known.contains(IdentifiedListen.artistKey(a.name)))
            a,
      ];
    }
    var skips = 0;
    var measured = 0;
    var whole = 0;
    final byDay = <DateTime, Duration>{};
    for (final l in inside) {
      if (l.listened <= Duration.zero) continue;
      if (l.listened < ListeningStats.playThreshold) skips++;
      if (l.duration case final length? when length > Duration.zero) {
        measured++;
        if (l.listened >= length * finishedShare) whole++;
      }
      final at = l.startedAt;
      byDay.update(
        DateTime(at.year, at.month, at.day),
        (d) => d + l.listened,
        ifAbsent: () => l.listened,
      );
    }
    ({DateTime day, Duration listened})? record;
    for (final e in byDay.entries) {
      if (record == null || e.value > record.listened) {
        record = (day: e.key, listened: e.value);
      }
    }
    return ListeningSummary._(
      period,
      stats,
      [for (final e in months.entries) (month: e.key, listened: e.value)],
      newArtists,
      skips: skips,
      finished: measured == 0 ? null : whole / measured,
      musicDays: byDay.length,
      days: _daysCounted(period, listens, now ?? DateTime.now()),
      recordDay: record,
    );
  }

  /// A play heard this much of its length was heard to the end.
  static const finishedShare = 0.9;

  /// The days [period] could have had music: from its start, or the first play ever recorded
  /// if that came later, to its end or today.
  static int _daysCounted(
    SummaryPeriod period,
    List<Listen> listens,
    DateTime now,
  ) {
    final first = listens.firstOrNull?.startedAt;
    final from = first != null && first.isAfter(period.from)
        ? first
        : period.from;
    final to = now.isBefore(period.to)
        ? now
        : period.to.subtract(const Duration(days: 1));
    // In UTC, so a change of clocks doesn't lose a day.
    return DateTime.utc(
          to.year,
          to.month,
          to.day,
        ).difference(DateTime.utc(from.year, from.month, from.day)).inDays +
        1;
  }

  final SummaryPeriod period;
  final ListeningStats stats;

  /// Each month of the period, with what was heard in it.
  final List<({DateTime month, Duration listened})> months;

  /// Artists first heard in the period, most played first; `null` when the stats began in it
  /// (no way to tell).
  final List<StatsEntry>? newArtists;

  /// Plays given up before [ListeningStats.playThreshold].
  final int skips;

  /// The share of plays heard to the end, among those whose length is known.
  final double? finished;

  /// Days with anything played, of [days].
  final int musicDays;
  final int days;

  /// The day with the most listening.
  final ({DateTime day, Duration listened})? recordDay;
}
