String twoDigits(int n) => n.toString().padLeft(2, '0');

/// "2026-12-22": for files and logs, sorted by name = sorted by date.
String isoDay(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-${twoDigits(t.month)}-${twoDigits(t.day)}';

/// "22.12.2026"
String dottedDay(DateTime t) =>
    '${twoDigits(t.day)}.${twoDigits(t.month)}.${t.year}';

/// "08:05"
String clockTime(DateTime t) => '${twoDigits(t.hour)}:${twoDigits(t.minute)}';

String megabytes(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);
