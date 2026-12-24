import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'combined_search.dart';
import 'language_codes.dart';

/// The parts of [QueueFilter] with values to tick.
enum QueueFilterGroup {
  /// Decades by their first year: "1990".
  years,

  /// music.db's genres in lower case.
  genres,

  /// ISO 639-3 codes.
  languages,

  /// `Mood.key`s.
  moods,
}

/// "Filtr kolejki": while it's on, the queue passes over (and hides) songs that don't fit what's
/// ticked. A song fits a [QueueFilterGroup] when it has any of the values ticked there, and has
/// to fit every group with something ticked, and "Polubione" / "Dostępne offline" when on.
/// [unknown] stands for a song without a value ("Bez nastroju", "Bez roku"). Nothing ticked:
/// nothing is passed over.
class QueueFilter extends ChangeNotifier {
  /// [moodsOf]: the `Mood.key`s of a song; [knownMoods]: of every mood shown now, so a ticked
  /// mood that's gone (deleted, another account's) doesn't count. [moodChanges], [likedChanges]
  /// and [offlineChanges] notify when what the filter asks about may have changed.
  QueueFilter({
    required this._moodsOf,
    required this._knownMoods,
    this._isLiked,
    this._isOffline,
    this._moodChanges,
    this._likedChanges,
    this._offlineChanges,
  }) {
    _moodChanges?.addListener(_onMoodsChanged);
    _likedChanges?.addListener(_onLikedChanged);
    _offlineChanges?.addListener(_onOfflineChanged);
  }

  /// The value of songs music.db has none for (or that aren't in it).
  static const unknown = '';

  // Named when it only filtered by mood; renaming them would drop the user's ticks.
  static const _enabledKey = 'mood_filter.enabled';
  static const _untaggedKey = 'mood_filter.untagged';
  static const _offWhenAddedKey = 'mood_filter.off_when_added';
  static const _likedKey = 'mood_filter.liked';
  static const _offlineKey = 'mood_filter.offline';
  static String _keyOf(QueueFilterGroup group) => 'mood_filter.${group.name}';

  final Set<String> Function(SearchHit hit) _moodsOf;
  final Set<String> Function() _knownMoods;
  final bool Function(SearchHit hit)? _isLiked;
  final bool Function(SearchHit hit)? _isOffline;
  final Listenable? _moodChanges;
  final Listenable? _likedChanges;
  final Listenable? _offlineChanges;

  bool _enabled = false;
  bool _liked = false;
  bool _offline = false;
  Map<QueueFilterGroup, Set<String>> _ticked = const {};
  bool _offWhenAdded = true;

  /// The switch; the ticks are kept while it's off.
  bool get enabled => _enabled;

  /// "Polubione": only liked songs.
  bool get liked => _liked;

  /// "Dostępne offline": only songs whose audio is on the phone.
  bool get offline => _offline;

  /// The values ticked in [group] that count: without moods no longer shown.
  Set<String> ticked(QueueFilterGroup group) {
    final values = _ticked[group] ?? const <String>{};
    if (group != QueueFilterGroup.moods || values.isEmpty) return values;
    final known = _knownMoods();
    return {
      for (final value in values)
        if (value == unknown || known.contains(value)) value,
    };
  }

  /// A song added to the queue by hand that the filter would pass over switches it off and
  /// clears the ticks (the default; user's choice); otherwise it's added, hidden and passed over.
  bool get offWhenAdded => _offWhenAdded;

  /// Anything is ticked, whether or not the filter is on.
  bool get hasTicks =>
      _liked ||
      _offline ||
      QueueFilterGroup.values.any((group) => ticked(group).isNotEmpty);

  /// Songs are being passed over: switched on, with something ticked.
  bool get active => _enabled && hasTicks;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _enabled = prefs.getBool(_enabledKey) ?? false;
    _liked = prefs.getBool(_likedKey) ?? false;
    _offline = prefs.getBool(_offlineKey) ?? false;
    _ticked = {
      for (final group in QueueFilterGroup.values)
        group: {...?prefs.getStringList(_keyOf(group))},
    };
    if (prefs.getBool(_untaggedKey) ?? false) {
      _ticked[QueueFilterGroup.moods]!.add(unknown);
    }
    _offWhenAdded = prefs.getBool(_offWhenAddedKey) ?? true;
    notifyListeners();
  }

  /// What [hit] has in [group]; `{unknown}` when nothing's known.
  Set<String> valuesOf(QueueFilterGroup group, SearchHit hit) {
    final Set<String> values;
    switch (group) {
      case QueueFilterGroup.years:
        // A year still to come is a mistake in music.db.
        final year = hit.year;
        values = {
          if (year != null && year > 0 && year <= DateTime.now().year)
            '${year ~/ 10 * 10}',
        };
      case QueueFilterGroup.genres:
        values = {
          for (final genre in hit.mainSong?.genres ?? const <String>[])
            genre.toLowerCase(),
        };
      case QueueFilterGroup.languages:
        values = {
          for (final code in languagesOf(hit.mainSong?.language))
            if (code != unknownLanguage) code,
        };
      case QueueFilterGroup.moods:
        values = _moodsOf(hit);
    }
    return values.isEmpty ? const {unknown} : values;
  }

  bool isLiked(SearchHit hit) => _isLiked?.call(hit) ?? false;

  bool isOffline(SearchHit hit) => _isOffline?.call(hit) ?? false;

  /// Whether the queue plays [hit]; always while the filter isn't [active].
  bool allows(SearchHit hit) {
    if (!_enabled) return true;
    for (final group in QueueFilterGroup.values) {
      final wanted = ticked(group);
      if (wanted.isNotEmpty && !valuesOf(group, hit).any(wanted.contains)) {
        return false;
      }
    }
    return (!_liked || isLiked(hit)) && (!_offline || isOffline(hit));
  }

  Future<void> setEnabled(bool value) async {
    if (value == _enabled) return;
    _enabled = value;
    notifyListeners();
    await _save();
  }

  /// Ticks [value] in [group] or unticks it; ticking anything switches the filter on.
  Future<void> setTicked(
    QueueFilterGroup group,
    String value,
    bool ticked,
  ) async {
    final values = {...?_ticked[group]};
    ticked ? values.add(value) : values.remove(value);
    _ticked = {..._ticked, group: values};
    if (ticked) _enabled = true;
    notifyListeners();
    await _save();
  }

  Future<void> setLiked(bool value) async {
    _liked = value;
    if (value) _enabled = true;
    notifyListeners();
    await _save();
  }

  Future<void> setOffline(bool value) async {
    _offline = value;
    if (value) _enabled = true;
    notifyListeners();
    await _save();
  }

  /// Switches the filter off and clears the ticks.
  Future<void> reset() async {
    _enabled = false;
    _liked = false;
    _offline = false;
    _ticked = const {};
    notifyListeners();
    await _save();
  }

  Future<void> setOffWhenAdded(bool value) async {
    _offWhenAdded = value;
    notifyListeners();
    await _save();
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, _enabled);
    await prefs.setBool(_likedKey, _liked);
    await prefs.setBool(_offlineKey, _offline);
    await prefs.setBool(_offWhenAddedKey, _offWhenAdded);
    for (final group in QueueFilterGroup.values) {
      final values = _ticked[group] ?? const <String>{};
      if (group == QueueFilterGroup.moods) {
        await prefs.setBool(_untaggedKey, values.contains(unknown));
        await prefs.setStringList(_keyOf(group), [
          for (final value in values)
            if (value != unknown) value,
        ]);
      } else {
        await prefs.setStringList(_keyOf(group), [...values]);
      }
    }
  }

  /// A song put into a mood, liked or downloaded changes what's passed over only when that's
  /// ticked: the queue's listeners do real work.
  void _onMoodsChanged() {
    if (_enabled && (_ticked[QueueFilterGroup.moods]?.isNotEmpty ?? false)) {
      notifyListeners();
    }
  }

  void _onLikedChanged() {
    if (_enabled && _liked) notifyListeners();
  }

  void _onOfflineChanged() {
    if (_enabled && _offline) notifyListeners();
  }

  @override
  void dispose() {
    _moodChanges?.removeListener(_onMoodsChanged);
    _likedChanges?.removeListener(_onLikedChanged);
    _offlineChanges?.removeListener(_onOfflineChanged);
    super.dispose();
  }
}

/// Makes the [QueueFilter] reachable from any screen.
class QueueFilterScope extends InheritedNotifier<QueueFilter> {
  const QueueFilterScope({
    super.key,
    required QueueFilter super.notifier,
    required super.child,
  });

  static QueueFilter? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<QueueFilterScope>()?.notifier;
}
