import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'combined_search.dart';
import 'language_codes.dart';
import 'similar_songs.dart';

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

  /// Who recommended the song (Ja › Znajomi): `LaterPerson.id`s and [QueueFilter.anyone].
  friends,
}

/// What a value ticked in [QueueFilter] asks for; a chip's taps go through them in this order.
enum FilterMark {
  none,

  /// "Tylko to": only songs with it (or with another one marked so in its group).
  only,

  /// "Bez tego": no song with it.
  without;

  FilterMark get next => values[(index + 1) % values.length];
}

/// "Filtr kolejki": while it's on, the queue passes over (and hides) songs that don't fit what's
/// ticked. A song fits a [QueueFilterGroup] when it has any of the values marked
/// [FilterMark.only] there (if there are any) and none marked [FilterMark.without], and has to
/// fit every group, "Polubione" and "Dostępne offline" too. [unknown] stands for a song without
/// a value ("Bez nastroju", "Bez roku"). Songs like one the user picked or kept skipping
/// ([SimilarCut]) are passed over too. Nothing ticked: nothing is.
class QueueFilter extends ChangeNotifier {
  /// [moodsOf]: the `Mood.key`s of a song; [knownMoods]: of every mood shown now, so a ticked
  /// mood that's gone (deleted, another account's) doesn't count; [friendsOf] and
  /// [knownFriends] likewise for the friends who recommended it. [moodChanges], [likedChanges],
  /// [offlineChanges] and [friendChanges] notify when what the filter asks about may have
  /// changed.
  QueueFilter({
    required this._moodsOf,
    required this._knownMoods,
    this._isLiked,
    this._isOffline,
    this._friendsOf,
    this._knownFriends,
    this._moodChanges,
    this._likedChanges,
    this._offlineChanges,
    this._friendChanges,
  }) {
    _moodChanges?.addListener(_onMoodsChanged);
    _likedChanges?.addListener(_onLikedChanged);
    _offlineChanges?.addListener(_onOfflineChanged);
    _friendChanges?.addListener(_onFriendsChanged);
  }

  /// The value of songs music.db has none for (or that aren't in it).
  static const unknown = '';

  /// In [QueueFilterGroup.friends]: recommended by whichever friend.
  static const anyone = '*';

  // Named when it only filtered by mood; renaming them would drop the user's ticks.
  static const _enabledKey = 'mood_filter.enabled';
  static const _untaggedKey = 'mood_filter.untagged';
  static const _offWhenAddedKey = 'mood_filter.off_when_added';
  static const _likedKey = 'mood_filter.liked';
  static const _offlineKey = 'mood_filter.offline';
  static const _similarKey = 'mood_filter.similar';
  static const _similarShareKey = 'mood_filter.similar_share';
  static const _similarAfterSkipsKey = 'mood_filter.similar_after_skips';
  static const _skipsAlikeFromKey = 'mood_filter.skips_alike_from';

  /// Over real playlists 4–9 % of the songs are that alike, where 3 points would be up to a
  /// third of them.
  static const defaultSkipsAlikeFrom = 4;
  static const _likedWithoutKey = 'mood_filter.liked_without';
  static const _offlineWithoutKey = 'mood_filter.offline_without';
  static String _keyOf(QueueFilterGroup group) => 'mood_filter.${group.name}';
  static String _withoutKeyOf(QueueFilterGroup group) =>
      'mood_filter.${group.name}_without';

  final Set<String> Function(SearchHit hit) _moodsOf;
  final Set<String> Function() _knownMoods;
  final bool Function(SearchHit hit)? _isLiked;
  final bool Function(SearchHit hit)? _isOffline;
  final Set<String> Function(SearchHit hit)? _friendsOf;
  final Set<String> Function()? _knownFriends;
  final Listenable? _moodChanges;
  final Listenable? _likedChanges;
  final Listenable? _offlineChanges;
  final Listenable? _friendChanges;

  bool _enabled = false;
  FilterMark _liked = FilterMark.none;
  FilterMark _offline = FilterMark.none;
  Map<QueueFilterGroup, Map<String, FilterMark>> _marks = const {};
  bool _offWhenAdded = true;
  List<SimilarCut> _similar = const [];
  int _similarShare = 15;
  int _similarAfterSkips = 0;
  int _skipsAlikeFrom = defaultSkipsAlikeFrom;

  /// The switch; the ticks are kept while it's off.
  bool get enabled => _enabled;

  /// "Polubione".
  FilterMark get liked => _liked;

  /// "Dostępne offline": songs whose audio is on the phone.
  FilterMark get offline => _offline;

  /// The values ticked in [group] that count: without moods and friends no longer shown.
  Map<String, FilterMark> marks(QueueFilterGroup group) {
    final marks = _marks[group] ?? const <String, FilterMark>{};
    if (marks.isEmpty) return marks;
    final known = switch (group) {
      QueueFilterGroup.moods => _knownMoods(),
      QueueFilterGroup.friends => {anyone, ...?_knownFriends?.call()},
      _ => null,
    };
    if (known == null) return marks;
    return {
      for (final MapEntry(key: value, value: mark) in marks.entries)
        if (value == unknown || known.contains(value)) value: mark,
    };
  }

  /// The songs taken out for being like another one, for the queue playing now.
  List<SimilarCut> get similar => _similar;

  /// How many of the songs to come (%) "Odfiltruj podobne" takes out.
  int get similarShare => _similarShare;

  /// After this many similar songs skipped in a row the ones like them go out by themselves
  /// (`SimilarSkips`); 0: off (the default).
  int get similarAfterSkips => _similarAfterSkips;

  /// Songs skipped in a row count as alike from this many of a radio's points.
  int get skipsAlikeFrom => _skipsAlikeFrom;

  /// The last cut made by skipping, for a note about it.
  final skippedCut = ValueNotifier<SimilarCut?>(null);

  /// A song added to the queue by hand that the filter would pass over switches it off and
  /// clears the ticks (the default; user's choice); otherwise it's added, hidden and passed over.
  bool get offWhenAdded => _offWhenAdded;

  /// Anything is ticked, whether or not the filter is on.
  bool get hasTicks =>
      _liked != FilterMark.none ||
      _offline != FilterMark.none ||
      _similar.isNotEmpty ||
      QueueFilterGroup.values.any((group) => marks(group).isNotEmpty);

  /// Switched on with something ticked that says which songs to play or not, not only songs taken
  /// out as [similar]: "Dodaj pasujące" has something to go by.
  bool get describesSongs =>
      _enabled &&
      (_liked != FilterMark.none ||
          _offline != FilterMark.none ||
          QueueFilterGroup.values.any((group) => marks(group).isNotEmpty));

  /// Songs are being passed over: switched on, with something ticked.
  bool get active => _enabled && hasTicks;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _enabled = prefs.getBool(_enabledKey) ?? false;
    FilterMark markOf(String onlyKey, String withoutKey) =>
        prefs.getBool(onlyKey) ?? false
        ? FilterMark.only
        : prefs.getBool(withoutKey) ?? false
        ? FilterMark.without
        : FilterMark.none;
    _liked = markOf(_likedKey, _likedWithoutKey);
    _offline = markOf(_offlineKey, _offlineWithoutKey);
    _marks = {
      for (final group in QueueFilterGroup.values)
        group: {
          for (final value in [...?prefs.getStringList(_withoutKeyOf(group))])
            value: FilterMark.without,
          for (final value in [...?prefs.getStringList(_keyOf(group))])
            value: FilterMark.only,
        },
    };
    if (prefs.getBool(_untaggedKey) ?? false) {
      _marks[QueueFilterGroup.moods]![unknown] = FilterMark.only;
    }
    _offWhenAdded = prefs.getBool(_offWhenAddedKey) ?? true;
    _similarShare = prefs.getInt(_similarShareKey) ?? 15;
    _similarAfterSkips = prefs.getInt(_similarAfterSkipsKey) ?? 0;
    _skipsAlikeFrom = prefs.getInt(_skipsAlikeFromKey) ?? defaultSkipsAlikeFrom;
    try {
      _similar = [
        for (final cut in jsonDecode(prefs.getString(_similarKey) ?? '[]'))
          SimilarCut.fromJson(cut as Map<String, Object?>),
      ];
    } catch (e) {
      debugPrint('Reading the similar songs filtered out failed: $e');
    }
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
      case QueueFilterGroup.friends:
        final friends = _friendsOf?.call(hit) ?? const <String>{};
        values = {if (friends.isNotEmpty) anyone, ...friends};
    }
    return values.isEmpty ? const {unknown} : values;
  }

  bool isLiked(SearchHit hit) => _isLiked?.call(hit) ?? false;

  bool isOffline(SearchHit hit) => _isOffline?.call(hit) ?? false;

  /// Whether the queue plays [hit]; always while the filter isn't [active].
  /// [ignoringSimilarTo]: as if the songs like that one weren't taken out.
  bool allows(SearchHit hit, {int? ignoringSimilarTo}) {
    if (!_enabled) return true;
    if (hit.mainSong?.id case final id? when _similar.isNotEmpty) {
      for (final cut in _similar) {
        if (cut.songs.contains(id) && !cut.isOf(ignoringSimilarTo)) {
          return false;
        }
      }
    }
    for (final group in QueueFilterGroup.values) {
      final marks = this.marks(group);
      if (marks.isEmpty) continue;
      final has = {for (final value in valuesOf(group, hit)) marks[value]};
      if (has.contains(FilterMark.without) ||
          (marks.containsValue(FilterMark.only) &&
              !has.contains(FilterMark.only))) {
        return false;
      }
    }
    return _fits(_liked, hit, isLiked) && _fits(_offline, hit, isOffline);
  }

  static bool _fits(
    FilterMark mark,
    SearchHit hit,
    bool Function(SearchHit hit) has,
  ) => mark == FilterMark.none || has(hit) == (mark == FilterMark.only);

  Future<void> setEnabled(bool value) async {
    if (value == _enabled) return;
    _enabled = value;
    notifyListeners();
    await _save();
  }

  /// Marks [value] in [group]; marking anything switches the filter on.
  Future<void> setMark(
    QueueFilterGroup group,
    String value,
    FilterMark mark,
  ) async {
    final marks = {...?_marks[group]}..remove(value);
    if (mark != FilterMark.none) {
      marks[value] = mark;
      _enabled = true;
    }
    _marks = {..._marks, group: marks};
    notifyListeners();
    await _save();
  }

  Future<void> setLiked(FilterMark mark) async {
    _liked = mark;
    if (mark != FilterMark.none) _enabled = true;
    notifyListeners();
    await _save();
  }

  Future<void> setOffline(FilterMark mark) async {
    _offline = mark;
    if (mark != FilterMark.none) _enabled = true;
    notifyListeners();
    await _save();
  }

  /// Takes [cut]'s songs out (in place of an earlier cut for the same song) and switches the
  /// filter on. [afterSkips]: made by `SimilarSkips`, so told of by [skippedCut].
  Future<void> addSimilar(SimilarCut cut, {bool afterSkips = false}) async {
    _similar = [
      for (final other in _similar)
        if (!other.isOf(cut.seeds.last)) other,
      cut,
    ];
    _enabled = true;
    notifyListeners();
    if (afterSkips) skippedCut.value = cut;
    await _save();
  }

  Future<void> removeSimilar(SimilarCut cut) async {
    _similar = [
      for (final other in _similar)
        if (!identical(other, cut)) other,
    ];
    notifyListeners();
    await _save();
  }

  /// Another list plays: what was taken out was about the one before.
  Future<void> clearSimilar() async {
    if (_similar.isEmpty) return;
    _similar = const [];
    notifyListeners();
    await _save();
  }

  Future<void> setSimilarShare(int share) async {
    _similarShare = share;
    await _save();
  }

  Future<void> setSkipsAlikeFrom(int points) async {
    _skipsAlikeFrom = points;
    await _save();
  }

  Future<void> setSimilarAfterSkips(int skips) async {
    _similarAfterSkips = skips;
    notifyListeners();
    await _save();
  }

  /// Switches the filter off and clears the ticks.
  Future<void> reset() async {
    _enabled = false;
    _liked = FilterMark.none;
    _offline = FilterMark.none;
    _marks = const {};
    _similar = const [];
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
    await prefs.setBool(_likedKey, _liked == FilterMark.only);
    await prefs.setBool(_likedWithoutKey, _liked == FilterMark.without);
    await prefs.setBool(_offlineKey, _offline == FilterMark.only);
    await prefs.setBool(_offlineWithoutKey, _offline == FilterMark.without);
    await prefs.setBool(_offWhenAddedKey, _offWhenAdded);
    await prefs.setInt(_similarShareKey, _similarShare);
    await prefs.setInt(_similarAfterSkipsKey, _similarAfterSkips);
    await prefs.setInt(_skipsAlikeFromKey, _skipsAlikeFrom);
    await prefs.setString(
      _similarKey,
      jsonEncode([for (final cut in _similar) cut.toJson()]),
    );
    for (final group in QueueFilterGroup.values) {
      final marks = _marks[group] ?? const <String, FilterMark>{};
      List<String> marked(FilterMark mark) => [
        for (final entry in marks.entries)
          if (entry.value == mark) entry.key,
      ];
      await prefs.setStringList(
        _withoutKeyOf(group),
        marked(FilterMark.without),
      );
      final values = marked(FilterMark.only);
      if (group == QueueFilterGroup.moods) {
        await prefs.setBool(_untaggedKey, values.contains(unknown));
        await prefs.setStringList(_keyOf(group), [
          for (final value in values)
            if (value != unknown) value,
        ]);
      } else {
        await prefs.setStringList(_keyOf(group), values);
      }
    }
  }

  /// A song put into a mood, liked, downloaded or recommended changes what's passed over only when that's
  /// ticked: the queue's listeners do real work.
  void _onMoodsChanged() {
    if (_enabled && (_marks[QueueFilterGroup.moods]?.isNotEmpty ?? false)) {
      notifyListeners();
    }
  }

  void _onFriendsChanged() {
    if (_enabled && (_marks[QueueFilterGroup.friends]?.isNotEmpty ?? false)) {
      notifyListeners();
    }
  }

  void _onLikedChanged() {
    if (_enabled && _liked != FilterMark.none) notifyListeners();
  }

  void _onOfflineChanged() {
    if (_enabled && _offline != FilterMark.none) notifyListeners();
  }

  @override
  void dispose() {
    skippedCut.dispose();
    _moodChanges?.removeListener(_onMoodsChanged);
    _likedChanges?.removeListener(_onLikedChanged);
    _offlineChanges?.removeListener(_onOfflineChanged);
    _friendChanges?.removeListener(_onFriendsChanged);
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
