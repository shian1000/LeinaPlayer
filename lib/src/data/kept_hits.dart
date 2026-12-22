import 'package:flutter/foundation.dart';

import 'combined_search.dart';
import 'local_library.dart';
import 'song_catalog.dart';
import 'youtube_library.dart';

/// Counts the changes a [ChangeNotifier] tells about, so what's worked out from it can be kept
/// until the next one ([keptHits]).
mixin ChangeCount on ChangeNotifier {
  int _changes = 0;
  int get changes => _changes;

  @override
  void notifyListeners() {
    _changes++;
    super.notifyListeners();
  }

  /// Tells about something that lists of songs don't depend on.
  void notifyUncounted() => super.notifyListeners();
}

typedef _Kept = ({Object basis, List<SearchHit> hits});

final _keptBy = Expando<Map<Object, _Kept>>();

/// How many lists are kept per catalog; the longest unused go first.
const _keptLists = 40;

/// [compute]'s list of songs, kept under [key] until music.db, the phone's files, what the
/// phone knows of YouTube, or [basis] (whatever else the list depends on) changes. For lists
/// worked out in `build`, which runs again for much less than that (each song saved in the
/// cache, a scan starting…). The list can't be modified: it's shared by everyone who asks.
List<SearchHit> keptHits(
  Object key,
  SongCatalog catalog,
  LocalLibrary library,
  YouTubeLibrary youTube,
  List<SearchHit> Function() compute, {
  Object? basis,
}) {
  final now = (
    catalog.changes,
    catalog.moodsVersion,
    library,
    library.changes,
    youTube,
    youTube.changes,
    basis,
  );
  final lists = _keptBy[catalog] ??= {};
  final kept = lists.remove(key);
  final current = kept != null && kept.basis == now
      ? kept
      : (basis: now, hits: List<SearchHit>.unmodifiable(compute()));
  // Last again: the map keeps the order of insertion.
  lists[key] = current;
  if (lists.length > _keptLists) lists.remove(lists.keys.first);
  return current.hits;
}
