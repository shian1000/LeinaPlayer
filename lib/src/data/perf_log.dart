import 'dart:async';
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'error_log.dart';

/// One line of the [PerfLog]: [kind] is a letter — `F` a slow frame, `B` the main isolate
/// blocked, `Q` local.db's queue slow, `S` a named step ([PerfLog.span]), `W` a 10 s summary,
/// `L` the app's lifecycle, `N` a note ([PerfLog.note]).
class PerfRecord {
  const PerfRecord(this.at, this.kind, this.text);

  final DateTime at;
  final String kind;
  final String text;

  String get line => '${_stamp(at)} $kind $text';

  static String _stamp(DateTime at) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${at.year}-${two(at.month)}-${two(at.day)} '
        '${two(at.hour)}:${two(at.minute)}:${two(at.second)}.'
        '${at.millisecond.toString().padLeft(3, '0')}';
  }

  static final _start = RegExp(
    r'^(\d{4})-(\d\d)-(\d\d) (\d\d):(\d\d):(\d\d)\.(\d{3}) (\w) ',
  );

  static PerfRecord? parse(String line) {
    final m = _start.firstMatch(line);
    if (m == null) return null;
    return PerfRecord(
      DateTime(
        int.parse(m[1]!),
        int.parse(m[2]!),
        int.parse(m[3]!),
        int.parse(m[4]!),
        int.parse(m[5]!),
        int.parse(m[6]!),
        int.parse(m[7]!),
      ),
      m[8]!,
      line.substring(m.end),
    );
  }
}

/// A stall of [PerfLog.stall] or more, kept with what was recorded [PerfLog.eventBefore] before
/// it (and a moment after), longer than the rolling record.
class PerfEvent {
  const PerfEvent(this.at, this.title, this.records);

  final DateTime at;
  final String title;
  final List<PerfRecord> records;
}

/// "Rejestrator wydajności" (Synchronizacja › Raportowanie błędów › Telefon › Problemy): while
/// switched on, what makes the app stutter — slow frames, the main isolate blocked (a timer's
/// lateness), local.db's sqflite queue (`SELECT 1`'s time), named heavy steps ([span]) and the
/// context (screen, music, foreground, catalog size, memory) — for the last [keepFor] in
/// `<support dir>/perf_log.txt`, and each stall of [stall] or more with [eventBefore] before it
/// in `perf_events.txt`. Its [report] goes with "Zgłoś problem". Switched off it costs a bool
/// check per [span] and keeps nothing.
class PerfLog extends ChangeNotifier {
  PerfLog({Future<Directory> Function()? directory, DateTime Function()? now})
    : _directory = directory ?? getApplicationSupportDirectory,
      _now = now ?? DateTime.now;

  static final instance = PerfLog();

  static const enabledKey = 'perf_log.enabled';
  static const keepFor = Duration(minutes: 30);
  static const maxBytes = 2 * 1024 * 1024;
  static const slowFrame = Duration(milliseconds: 40);
  static const blocked = Duration(milliseconds: 100);
  static const stall = Duration(seconds: 1);
  static const eventBefore = Duration(seconds: 10);
  static const eventAfter = Duration(seconds: 2);
  static const keepEventsFor = Duration(days: 7);
  static const maxEvents = 20;
  static const _tick = Duration(milliseconds: 250);
  static const _window = Duration(seconds: 10);
  static const _ping = Duration(seconds: 5);
  static const _slowQuery = Duration(milliseconds: 300);
  static const _logFile = 'perf_log.txt';
  static const _eventsFile = 'perf_events.txt';

  final Future<Directory> Function() _directory;
  final DateTime Function() _now;

  /// Set by the app: whether music plays, how many songs music.db has, a `SELECT 1` on
  /// local.db, and the screen in front.
  bool Function()? playing;
  int Function()? catalogSize;
  Future<void> Function()? pingDatabase;
  String Function()? screen;

  /// The tab and its top screen, from `AppShell`, for [screen].
  String Function()? tabScreen;

  bool _enabled = false;
  bool get enabled => _enabled;

  List<PerfRecord> _records = [];
  List<PerfEvent> _events = [];
  List<PerfRecord> get records => List.unmodifiable(_records);
  List<PerfEvent> get events => List.unmodifiable(_events);

  Timer? _ticker;
  Timer? _windowTimer;
  Timer? _pingTimer;
  Timer? _eventTimer;
  DateTime? _eventAt;
  String? _eventTitle;
  final _clock = Stopwatch();
  int _lastTick = 0;
  bool _lastTickForeground = true;
  bool _timingsOn = false;
  AppLifecycleListener? _lifecycle;
  AppLifecycleState? _state;
  bool _changed = false;
  bool _eventsChanged = false;
  Future<void> _writes = Future.value();

  // This window's figures.
  int _frames = 0;
  int _slowFrames = 0;
  int _worstFrame = 0;
  int _worstBlock = 0;
  int? _lastPing;
  int _worstPing = 0;
  int _ticks = 0;
  int _peakRss = 0;
  bool _pinging = false;

  bool get _foreground => _state == null || _state == AppLifecycleState.resumed;

  /// Reads the switch and, when on, what was recorded before (a stall that ended with the app
  /// killed is still there).
  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool(enabledKey) ?? false)) return;
    await _readFiles();
    _start();
    notifyListeners();
  }

  Future<void> setEnabled(bool on) async {
    if (on == _enabled) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(enabledKey, on);
    if (on) {
      _start();
      note('Rejestrator włączony');
    } else {
      _stop();
      await clear();
    }
    notifyListeners();
  }

  Future<void> clear() async {
    _records = [];
    _events = [];
    notifyListeners();
    _writes = _writes.then((_) async {
      for (final name in [_logFile, _eventsFile]) {
        final file = await _file(name);
        if (await file.exists()) await file.delete();
      }
    });
    await _writes;
  }

  /// Runs [work], recording how long it took under [name] when the recorder is on.
  static T span<T>(String name, T Function() work) {
    final log = instance;
    if (!log._enabled) return work();
    final watch = Stopwatch()..start();
    try {
      return work();
    } finally {
      log._spanDone(name, watch.elapsedMilliseconds);
    }
  }

  /// [span] for asynchronous work: the time until its future completes, waits included.
  static Future<T> spanAsync<T>(String name, Future<T> Function() work) async {
    final log = instance;
    if (!log._enabled) return work();
    final watch = Stopwatch()..start();
    try {
      return await work();
    } finally {
      log._spanDone(name, watch.elapsedMilliseconds);
    }
  }

  /// Something worth seeing among the timings (why a step ran, say).
  static void note(String text) {
    final log = instance;
    if (log._enabled) log._add('N', text);
  }

  void _spanDone(String name, int ms) {
    if (_collected case final collected?) {
      collected.add((name, ms));
    } else {
      _add('S', '$name $ms ms');
    }
  }

  List<(String, int)>? _collected;

  /// In a background isolate, which has no recorder: [span]s there go into the returned list,
  /// to be sent back and recorded with [steps].
  static List<(String, int)> collectSteps() {
    final log = instance.._enabled = true;
    return log._collected = [];
  }

  /// [collectSteps]' list, recorded as steps named "[prefix]: …".
  static void steps(String prefix, List<(String, int)> steps) {
    final log = instance;
    if (!log._enabled) return;
    for (final (name, ms) in steps) {
      log._spanDone('$prefix: $name', ms);
    }
  }

  void _start() {
    if (_enabled) return;
    _enabled = true;
    _clock
      ..reset()
      ..start();
    _lastTick = 0;
    _ticker = Timer.periodic(_tick, (_) => _onTick());
    _windowTimer = Timer.periodic(_window, (_) => _endWindow());
    _pingTimer = Timer.periodic(_ping, (_) => _doPing());
    try {
      SchedulerBinding.instance.addTimingsCallback(_onTimings);
      _timingsOn = true;
      _state = SchedulerBinding.instance.lifecycleState;
      _lifecycle = AppLifecycleListener(onStateChange: _onState);
    } catch (_) {
      // No binding (a unit test of the file format).
    }
  }

  void _stop() {
    _enabled = false;
    _ticker?.cancel();
    _windowTimer?.cancel();
    _pingTimer?.cancel();
    _eventTimer?.cancel();
    _eventTimer = null;
    _eventAt = null;
    _clock.stop();
    if (_timingsOn) {
      SchedulerBinding.instance.removeTimingsCallback(_onTimings);
      _timingsOn = false;
    }
    _lifecycle?.dispose();
    _lifecycle = null;
  }

  void _onState(AppLifecycleState state) {
    _state = state;
    _add('L', state.name);
  }

  void _onTick() {
    final now = _clock.elapsedMilliseconds;
    final late = now - _lastTick - _tick.inMilliseconds;
    _lastTick = now;
    // A second isolate's copy of the catalog lasts seconds: the 10 s summary alone misses it.
    if (++_ticks % 4 == 0) {
      final rss = ProcessInfo.currentRss;
      if (rss > _peakRss) _peakRss = rss;
    }
    // A gap that began in the background is Android freezing the app, not a stall.
    final counts = _lastTickForeground;
    _lastTickForeground = _foreground;
    if (late < blocked.inMilliseconds) return;
    if (!counts) {
      if (late >= stall.inMilliseconds) _add('L', 'przerwa w tle $late ms');
      return;
    }
    if (late > _worstBlock) _worstBlock = late;
    _add('B', '$late ms');
    if (late >= stall.inMilliseconds) {
      _stallSeen('Zablokowany wątek główny: $late ms');
    }
  }

  void _onTimings(List<FrameTiming> timings) {
    _frames += timings.length;
    for (final t in timings) {
      final total = t.totalSpan.inMilliseconds;
      if (total < slowFrame.inMilliseconds) continue;
      _slowFrames++;
      if (total > _worstFrame) _worstFrame = total;
      _add(
        'F',
        '$total ms (UI ${t.buildDuration.inMilliseconds}, '
            'raster ${t.rasterDuration.inMilliseconds})',
      );
      if (total >= stall.inMilliseconds && _foreground) {
        _stallSeen('Klatka $total ms');
      }
    }
  }

  Future<void> _doPing() async {
    final ping = pingDatabase;
    if (ping == null || _pinging) return;
    _pinging = true;
    final watch = Stopwatch()..start();
    try {
      await ping();
      final ms = watch.elapsedMilliseconds;
      _lastPing = ms;
      if (ms > _worstPing) _worstPing = ms;
      if (ms >= _slowQuery.inMilliseconds) {
        _add('Q', 'local.db SELECT 1 $ms ms');
      }
    } catch (e) {
      _add('Q', 'local.db SELECT 1 nieudany: $e');
    } finally {
      _pinging = false;
    }
  }

  void _endWindow() {
    final parts = [
      'klatki $_frames',
      if (_slowFrames > 0) 'wolne $_slowFrames (najdłuższa $_worstFrame ms)',
      if (_worstBlock > 0) 'blokada do $_worstBlock ms',
      if (_lastPing != null) 'local.db $_lastPing ms (maks. $_worstPing)',
      'ekran ${_safe(() => screen?.call()) ?? '?'}',
      'muzyka ${(_safe(() => playing?.call()) ?? false) ? 'gra' : 'nie'}',
      _foreground ? 'na wierzchu' : 'w tle (${_state?.name})',
      'utworów ${_safe(() => catalogSize?.call()) ?? '?'}',
      'pamięć ${ProcessInfo.currentRss ~/ (1 << 20)} MB '
          '(maks. ${_peakRss ~/ (1 << 20)})',
    ];
    _peakRss = 0;
    _frames = 0;
    _slowFrames = 0;
    _worstFrame = 0;
    _worstBlock = 0;
    _worstPing = 0;
    _add('W', parts.join(', '));
    _flush();
  }

  static T? _safe<T>(T? Function() read) {
    try {
      return read();
    } catch (_) {
      return null;
    }
  }

  void _add(String kind, String text) {
    _records.add(PerfRecord(_now(), kind, ErrorLog.scrub(text)));
    _changed = true;
  }

  /// Kept [eventAfter] later, with what came before; stalls meanwhile go into the same one.
  void _stallSeen(String title) {
    if (_eventAt != null) return;
    _eventAt = _now();
    _eventTitle = title;
    _eventTimer = Timer(eventAfter, _keepEvent);
  }

  void _keepEvent() {
    final at = _eventAt;
    _eventTimer = null;
    _eventAt = null;
    if (at == null) return;
    final from = at.subtract(eventBefore);
    _events.add(
      PerfEvent(at, _eventTitle ?? '', [
        for (final r in _records)
          if (!r.at.isBefore(from)) r,
      ]),
    );
    _eventsChanged = true;
    _pruneEvents();
    notifyListeners();
    _flush();
  }

  void _prune() {
    final since = _now().subtract(keepFor);
    final firstKept = _records.indexWhere((r) => !r.at.isBefore(since));
    if (firstKept < 0) {
      _records = [];
    } else if (firstKept > 0) {
      _records = _records.sublist(firstKept);
    }
    var size = _records.fold<int>(0, (n, r) => n + r.line.length + 1);
    var drop = 0;
    while (size > maxBytes && drop < _records.length) {
      size -= _records[drop++].line.length + 1;
    }
    if (drop > 0) _records = _records.sublist(drop);
  }

  void _pruneEvents() {
    final since = _now().subtract(keepEventsFor);
    _events.removeWhere((e) => e.at.isBefore(since));
    if (_events.length > maxEvents) {
      _events = _events.sublist(_events.length - maxEvents);
    }
  }

  /// Writes what changed; the rolling record is rewritten whole (some 100 KB in 30 min).
  Future<void> _flush() {
    final writeRecords = _changed;
    final writeEvents = _eventsChanged;
    _changed = false;
    _eventsChanged = false;
    if (writeRecords) _prune();
    final records = writeRecords
        ? _records.map((r) => '${r.line}\n').join()
        : null;
    final events = writeEvents ? _eventsText() : null;
    final done = _writes.then((_) async {
      if (records != null) await _write(_logFile, records);
      if (events != null) await _write(_eventsFile, events);
    });
    _writes = done.catchError((Object e) {
      debugPrint('Writing the performance log failed: $e');
    });
    return _writes;
  }

  /// For tests and before a report: everything recorded so far written out.
  Future<void> flush() {
    _changed = true;
    _eventsChanged = true;
    return _flush();
  }

  Future<void> _write(String name, String text) async {
    final file = await _file(name);
    await file.parent.create(recursive: true);
    await file.writeAsString(text, flush: true);
  }

  String _eventsText() {
    final out = StringBuffer();
    for (final e in _events) {
      out.writeln('=== ${PerfRecord._stamp(e.at)} ${e.title}');
      for (final r in e.records) {
        out.writeln(r.line);
      }
    }
    return out.toString();
  }

  Future<void> _readFiles() async {
    try {
      final log = await _file(_logFile);
      if (await log.exists()) {
        final read = (await log.readAsLines())
            .map(PerfRecord.parse)
            .whereType<PerfRecord>()
            .toList();
        _records = [...read, ..._records];
        _prune();
      }
      final events = await _file(_eventsFile);
      if (await events.exists()) {
        final read = <PerfEvent>[];
        final header = RegExp(
          r'^=== (\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3}) (.*)$',
        );
        for (final line in await events.readAsLines()) {
          final h = header.firstMatch(line);
          if (h != null) {
            final at = PerfRecord.parse('${h[1]} N x');
            if (at != null) read.add(PerfEvent(at.at, h[2]!, []));
          } else if (read.isNotEmpty) {
            if (PerfRecord.parse(line) case final r?) {
              read.last.records.add(r);
            }
          }
        }
        _events = [...read, ..._events];
        _pruneEvents();
      }
    } catch (e) {
      debugPrint('Reading the performance log failed: $e');
    }
  }

  Future<File> _file(String name) async =>
      File('${(await _directory()).path}/$name');

  /// What goes into "Zgłoś problem": a summary of the last [keepFor], each stall with what came
  /// before it, and every record but the 10 s summaries (those only within stalls); empty while
  /// switched off.
  String report() {
    if (!_enabled) return '';
    _prune();
    final out = StringBuffer();
    final windows = _records.where((r) => r.kind == 'W').length;
    final slow = _records.where((r) => r.kind == 'F').toList();
    final blocks = _records.where((r) => r.kind == 'B').toList();
    int ms(PerfRecord r) =>
        int.tryParse(RegExp(r'(\d+) ms').firstMatch(r.text)?[1] ?? '') ?? 0;
    int worst(List<PerfRecord> rs) =>
        rs.fold(0, (m, r) => ms(r) > m ? ms(r) : m);
    out.writeln(
      'Zapis: ${_records.isEmpty ? 'pusty' : 'od ${PerfRecord._stamp(_records.first.at)}'}'
      ' (${windows * _window.inSeconds} s pracy z rejestratorem)',
    );
    out.writeln(
      'Wolne klatki (>${slowFrame.inMilliseconds} ms): ${slow.length}, '
      'najdłuższa ${worst(slow)} ms',
    );
    out.writeln(
      'Zablokowany wątek główny (>${blocked.inMilliseconds} ms): '
      '${blocks.length} razy, najdłużej ${worst(blocks)} ms',
    );
    PerfRecord? biggest;
    var biggestMb = 0;
    for (final w in _records.where((r) => r.kind == 'W')) {
      final mb = int.tryParse(
        RegExp(r'\(maks\. (\d+)\)$').firstMatch(w.text)?[1] ?? '',
      );
      if (mb != null && mb > biggestMb) {
        biggestMb = mb;
        biggest = w;
      }
    }
    if (biggest != null) {
      out.writeln(
        'Pamięć: najwięcej $biggestMb MB (10 s do ${PerfRecord._stamp(biggest.at)}), '
        'szczyt procesu ${ProcessInfo.maxRss ~/ (1 << 20)} MB',
      );
    }
    final spans = <String, ({int count, int total, int max})>{};
    for (final r in _records.where((r) => r.kind == 'S')) {
      final m = RegExp(r'^(.*) (\d+) ms$').firstMatch(r.text);
      if (m == null) continue;
      final t = int.parse(m[2]!);
      final s = spans[m[1]!];
      spans[m[1]!] = (
        count: (s?.count ?? 0) + 1,
        total: (s?.total ?? 0) + t,
        max: s == null || t > s.max ? t : s.max,
      );
    }
    if (spans.isNotEmpty) {
      out.writeln('Kroki (razy, łącznie, najdłużej):');
      final sorted = spans.entries.toList()
        ..sort((a, b) => b.value.total.compareTo(a.value.total));
      for (final e in sorted) {
        out.writeln(
          '  ${e.key}: ${e.value.count}×, ${e.value.total} ms, ${e.value.max} ms',
        );
      }
    }
    out.writeln();
    out.writeln(
      'Przycinki ≥ ${stall.inSeconds} s (ostatnie ${keepEventsFor.inDays} dni):',
    );
    if (_events.isEmpty) out.writeln('  (brak)');
    for (final e in _events) {
      out.writeln('=== ${PerfRecord._stamp(e.at)} ${e.title}');
      for (final r in e.records) {
        out.writeln('  ${r.line}');
      }
    }
    out.writeln();
    out.writeln('Zapis bez podsumowań co ${_window.inSeconds} s:');
    final rest = _records.where((r) => r.kind != 'W').toList();
    const maxLines = 400;
    if (rest.length > maxLines) {
      out.writeln('  (pominięto ${rest.length - maxLines} starszych)');
    }
    for (final r in rest.skip(
      rest.length > maxLines ? rest.length - maxLines : 0,
    )) {
      out.writeln('  ${r.line}');
    }
    if (_records.where((r) => r.kind == 'W').lastOrNull case final w?) {
      out.writeln('Ostatnie podsumowanie: ${w.line}');
    }
    return out.toString().trimRight();
  }

  @visibleForTesting
  void debugAdd(String kind, String text) => _add(kind, text);

  @visibleForTesting
  void debugStart() => _start();

  @visibleForTesting
  void debugStall(String title) {
    _stallSeen(title);
    _eventTimer?.cancel();
    _keepEvent();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }
}

/// Which screen is in front, for [PerfLog.screen]: the route on top of a navigator it watches,
/// named by its first widget whose type ends in "Screen", "Sheet" or "Player".
class PerfRouteObserver extends NavigatorObserver {
  final _routes = <Route<dynamic>>[];

  int get depth => _routes.length;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.add(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.remove(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final i = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (i >= 0 && newRoute != null) {
      _routes[i] = newRoute;
    } else if (newRoute != null) {
      _routes.add(newRoute);
    }
  }

  String? get top => _routes.isEmpty ? null : describe(_routes.last);

  static final _names = Expando<String>();
  static final _screenName = RegExp(r'(Screen|Sheet|Player|Dialog)$');

  static String describe(Route<dynamic> route) {
    final known = _names[route];
    if (known != null) return known;
    final context = route is ModalRoute ? route.subtreeContext : null;
    if (context is! Element) return route.runtimeType.toString();
    final queue = <Element>[context];
    for (var i = 0; i < queue.length && i < 3000; i++) {
      final name = queue[i].widget.runtimeType.toString();
      if (_screenName.hasMatch(name)) {
        return _names[route] = name;
      }
      queue[i].visitChildElements(queue.add);
    }
    return route.runtimeType.toString();
  }
}
