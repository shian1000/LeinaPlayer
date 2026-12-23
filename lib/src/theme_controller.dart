import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/language_codes.dart';
import 'data/latin_names.dart';
import 'data/lyrics_transliteration.dart';
import 'data/text_normalizer.dart';
import 'data/theme_repository.dart';
import 'l10n.dart';
import 'data/progress_value.dart';
import 'theme.dart';
import 'theme_suggestions.dart';

/// "Ustawienia › Wygląd › Filtry do albumów": a look laid over every album cover.
enum CoverFilter {
  none,

  /// Blue-green, grainy, with scan lines — like Serial Experiments Lain (1996).
  lain,

  /// One colour on black: shades come from how many dots are lit, like old monochrome screens.
  monochrome;

  /// The filters' own names (Lain, Monochromatic) stay as they are in every language.
  String get label => switch (this) {
    none => l10n.themeControllerCoverFilterNone,
    lain => 'Lain',
    monochrome => 'Monochromatic',
  };
}

/// What "Ustawienia › Wygląd › Panel pod okładką" may show in the full player in place of the
/// cover, in this order.
enum CoverPanelPart {
  /// The time, the song's names and its quality, like an old player's LCD.
  lcd,

  /// The spectrum analyser: bars moving with the music, from the file (`spectrum_analyser.dart`).
  spectrum,

  /// "Korektor": its switch, presets and sliders (`widgets/equalizer_bands.dart`).
  equalizer,
}

/// Whether the full player opens on its cover or on the panel ("Zaczynaj od").
enum CoverPanelStart {
  /// The panel when the theme says so ([AppPalette.panelFirst]), otherwise [last].
  theme,

  /// As it was left: a tap on the cover or the panel is remembered.
  last,
  cover,
  panel,
}

/// "Ustawienia › Wygląd › Jednolite tło odtwarzacza": what the players' background is.
enum PlayerBackground {
  /// Tinted with the album cover's colour, like the reference app.
  cover,

  /// The theme's own colours only.
  solid,
}

/// "Ustawienia › Wygląd": the chosen light and dark theme and which of the two is shown.
/// Saved in `shared_preferences`, so the choice survives restarts.
class ThemeController extends ChangeNotifier {
  ThemeController({
    ThemeRepository? repository,
    Future<Directory> Function()? storageRoot,
  }) : repository = repository ?? ThemeRepository(),
       _storageRoot = storageRoot ?? getApplicationSupportDirectory;

  final ThemeRepository repository;
  final Future<Directory> Function() _storageRoot;

  static const _downloadedKey = 'appearance.downloaded_themes';

  /// Before themes could be downloaded this was the default, saved by nobody.
  static const _oldDefaultDark = 'Lain';
  static const _lightKey = 'appearance.light_theme';
  static const _darkKey = 'appearance.dark_theme';
  static const _darkModeKey = 'appearance.dark_mode';
  static const _followSystemKey = 'appearance.follow_system';
  static const _coverFilterKey = 'appearance.cover_filter';
  static const _monochromeColorKey = 'appearance.monochrome_color';
  static const _monochromeBackgroundKey = 'appearance.monochrome_background';
  static const _savedColorsKey = 'appearance.saved_colors';
  // A bool before the three ways of LatinNames (true: in brackets).
  static const _oldLatinNamesKey = 'appearance.latin_names';
  static const _latinNamesKey = 'appearance.latin_names_mode';
  static const _lyricsTransliterationKey = 'appearance.lyrics_transliteration';
  // One method or "none" before both could be ticked.
  static const _oldTransliterationMethodKey =
      'appearance.transliteration_method';
  static const _transliterationMethodsKey =
      'appearance.transliteration_methods';
  static const _ukrainianTransliterationKey =
      'appearance.ukrainian_transliteration';
  static const _excludedLanguagesKey =
      'appearance.transliteration_excluded_languages';
  static const _languageKey = 'appearance.language';
  static const _coverPanelKey = 'appearance.cover_panel';
  static const _coverPanelPartsKey = 'appearance.cover_panel_parts';

  /// The parts there were when [_coverPanelPartsKey] was saved, so a part added since shows.
  static const _coverPanelKnownPartsKey = 'appearance.cover_panel_known_parts';
  static const _coverPanelStartKey = 'appearance.cover_panel_start';
  static const _playerBackgroundKey = 'appearance.player_background';
  static const maxSavedColors = 8;
  static String _strengthKey(CoverFilter f) =>
      'appearance.cover_filter_strength.${f.name}';

  /// Phosphor green.
  static const defaultMonochromeColor = Color(0xFFC6F27B);

  AppThemeDef _light = lightThemes.first;
  AppThemeDef _dark = dummifyTheme;
  List<ThemeFile> _downloaded = const [];
  final _loadedFonts = <String>{};
  bool _darkMode = true;
  bool _followSystem = false;
  CoverFilter _coverFilter = CoverFilter.none;
  Color _monochromeColor = defaultMonochromeColor;
  Map<CoverFilter, double> _strengths = const {};
  Color? _monochromeBackground;
  List<Color> _savedColors = const [];
  LatinNames _latinNames = LatinNames.inBrackets;
  LyricsTransliteration _lyricsTransliteration =
      LyricsTransliteration.onRequest;
  Set<TransliterationMethod> _transliterationMethods = TransliterationMethod
      .values
      .toSet();
  UkrainianTransliteration _ukrainianTransliteration =
      UkrainianTransliteration.national;
  Set<String> _excludedLanguages = const {};
  bool _coverPanel = false;
  Set<CoverPanelPart> _coverPanelParts = CoverPanelPart.values.toSet();
  CoverPanelStart _coverPanelStart = CoverPanelStart.theme;
  PlayerBackground _playerBackground = PlayerBackground.cover;

  /// "Jednolite tło odtwarzacza".
  PlayerBackground get playerBackground => _playerBackground;

  /// The settings [theme] proposes; the built-in Dummify ones propose the app's defaults.
  ThemeSuggestions suggestionsFor(AppThemeDef theme) =>
      _fileOf(theme.id)?.suggestions ??
      ([...lightThemes, ...darkThemes].any((t) => t.id == theme.id)
          ? ThemeSuggestions.defaults
          : const ThemeSuggestions());

  /// "Panel pod okładką": a tap on the full player's cover shows the panel instead.
  bool get coverPanel => _coverPanel;

  /// The panel's ticked parts.
  Set<CoverPanelPart> get coverPanelParts => _coverPanelParts;

  /// "Zaczynaj od".
  CoverPanelStart get coverPanelStart => _coverPanelStart;

  /// The parts the full player's panel shows, in their order; empty when it's off — the cover
  /// then doesn't react to a tap.
  List<CoverPanelPart> get shownCoverPanelParts => _coverPanel
      ? [
          for (final part in CoverPanelPart.values)
            if (_coverPanelParts.contains(part)) part,
        ]
      : const [];

  /// "Nazwy w alfabecie łacińskim": names in another alphabet with their Latin form from
  /// music.db, "Кино (Kino)" (`latin_names.dart`).
  LatinNames get latinNames => _latinNames;

  /// "Transliteracja tekstów piosenek" (`lyrics_transliteration.dart`).
  LyricsTransliteration get lyricsTransliteration => _lyricsTransliteration;

  /// "Metoda transliteracji": the ticked ones.
  Set<TransliterationMethod> get transliterationMethods =>
      _transliterationMethods;

  /// "Alternatywne metody transliteracji › Ukraiński".
  UkrainianTransliteration get ukrainianTransliteration =>
      _ukrainianTransliteration;

  /// "Języki wyłączone z transliteracji": music.db's `songs.language` codes whose songs show
  /// neither Latin names nor transliterated lyrics.
  Set<String> get excludedLanguages => _excludedLanguages;

  /// [latinNames] for a song in [language]: [LatinNames.original] when it's excluded.
  LatinNames latinNamesFor(String? language) =>
      excludedFromTransliteration(language, _excludedLanguages)
      ? LatinNames.original
      : _latinNames;

  /// Whether the lyrics card offers to transliterate the lyrics of a song in [language]: "Na
  /// życzenie" or "Zawsze", a method ticked, and a language not left out.
  bool offersLyricsTransliteration(String? language) =>
      _lyricsTransliteration != LyricsTransliteration.never &&
      _transliterationMethods.isNotEmpty &&
      !excludedFromTransliteration(language, _excludedLanguages);

  CoverFilter get coverFilter => _coverFilter;

  /// The one colour of [CoverFilter.monochrome].
  Color get monochromeColor => _monochromeColor;

  /// The colour of unlit dots in [CoverFilter.monochrome]; `null`: the dot colour, dimmed.
  Color? get monochromeBackground => _monochromeBackground;

  /// Colours the user picked themselves, newest first (at most [maxSavedColors]).
  List<Color> get savedColors => _savedColors;

  /// How strongly [filter] is applied, 0–1 (the cover mixed with its filtered look); each filter
  /// keeps its own.
  double strengthOf(CoverFilter filter) => _strengths[filter] ?? 1;

  /// [strengthOf] the chosen filter.
  double get coverFilterStrength => strengthOf(_coverFilter);

  AppThemeDef get light => _light;
  AppThemeDef get dark => _dark;

  /// The built-in light themes and the downloaded ones, offered under "Motyw jasny".
  List<AppThemeDef> get availableLight => _available(Brightness.light);

  /// The built-in dark themes and the downloaded ones, offered under "Motyw ciemny".
  List<AppThemeDef> get availableDark => _available(Brightness.dark);

  List<AppThemeDef> _available(Brightness brightness) => [
    ...brightness == Brightness.dark ? darkThemes : lightThemes,
    for (final file in _downloaded)
      if (file.def.brightness == brightness) file.def,
  ];

  /// The version on the phone of a downloaded theme; `null` when it isn't downloaded.
  int? downloadedVersion(String id) => _fileOf(id)?.version;

  ThemeFile? _fileOf(String id) =>
      _downloaded.where((f) => f.id == id).firstOrNull;

  /// "Przełącz na tryb ciemny" — ignored while [followSystem] is on.
  bool get darkMode => _darkMode;

  /// "Systemowe przełączanie trybu ciemnego".
  bool get followSystem => _followSystem;

  ThemeMode get themeMode => _followSystem
      ? ThemeMode.system
      : (_darkMode ? ThemeMode.dark : ThemeMode.light);

  /// "Ustawienia › Wygląd › Język": one of [availableLanguages]' tags or [systemLanguageTag].
  String get languageTag => _languageTag;
  String _languageTag = systemLanguageTag;

  /// For `MaterialApp.locale`: `null` while following the phone, which then resolves it with
  /// [resolveSystemLocale] (and again whenever the phone's language changes).
  Locale? get locale => languageByTag(_languageTag)?.locale;

  /// The saved language for [l10n] before [load]: the media notification's channel is named
  /// while starting, before the backup restore that [load] has to wait for.
  static Future<void> applySavedLanguage() async {
    final tag = (await SharedPreferences.getInstance()).getString(_languageKey);
    setAppLocale(localeForTag(tag ?? systemLanguageTag));
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final languageTag = prefs.getString(_languageKey);
    if (languageTag != null && languageByTag(languageTag) != null) {
      _languageTag = languageTag;
    }
    setAppLocale(localeForTag(_languageTag));
    _downloaded = _sorted([
      for (final raw in prefs.getStringList(_downloadedKey) ?? const <String>[])
        ?_parse(raw),
    ]);
    // No saved theme on a phone that already has settings: it was on the old default. A new
    // install saves its own at once, so later starts can tell the two apart.
    if (!prefs.containsKey(_darkKey)) {
      await prefs.setString(
        _darkKey,
        prefs.getKeys().isEmpty ? _dark.id : _oldDefaultDark,
      );
    }
    final lightId = prefs.getString(_lightKey);
    final darkId = prefs.getString(_darkKey);
    _light = _byId(availableLight, lightId) ?? _light;
    _dark = _byId(availableDark, darkId) ?? _dark;
    await Future.wait([_loadFonts(_light), _loadFonts(_dark)]);
    _darkMode = prefs.getBool(_darkModeKey) ?? _darkMode;
    _followSystem = prefs.getBool(_followSystemKey) ?? _followSystem;
    _latinNames =
        LatinNames.values.asNameMap()[prefs.getString(_latinNamesKey)] ??
        switch (prefs.getBool(_oldLatinNamesKey)) {
          false => LatinNames.original,
          _ => _latinNames,
        };
    _lyricsTransliteration =
        LyricsTransliteration.values.asNameMap()[prefs.getString(
          _lyricsTransliterationKey,
        )] ??
        _lyricsTransliteration;
    final byName = TransliterationMethod.values.asNameMap();
    _transliterationMethods = switch ((
      prefs.getStringList(_transliterationMethodsKey),
      prefs.getString(_oldTransliterationMethodKey),
    )) {
      (final names?, _) => {for (final name in names) ?byName[name]},
      (null, 'none') => {},
      _ => _transliterationMethods,
    };
    _ukrainianTransliteration =
        UkrainianTransliteration.values.asNameMap()[prefs.getString(
          _ukrainianTransliterationKey,
        )] ??
        _ukrainianTransliteration;
    final excludedLanguages = prefs.getStringList(_excludedLanguagesKey);
    _excludedLanguages = {...?excludedLanguages?.map(languageCode)};
    // Saved before music.db's languages became codes (2026-11-25): English names.
    if (excludedLanguages != null &&
        !excludedLanguages.every(_excludedLanguages.contains)) {
      await prefs.setStringList(
        _excludedLanguagesKey,
        _excludedLanguages.toList()..sort(),
      );
    }
    _coverFilter =
        CoverFilter.values
            .where((f) => f.name == prefs.getString(_coverFilterKey))
            .firstOrNull ??
        _coverFilter;
    final color = prefs.getInt(_monochromeColorKey);
    if (color != null) _monochromeColor = Color(color);
    final background = prefs.getInt(_monochromeBackgroundKey);
    _monochromeBackground = background == null ? null : Color(background);
    _savedColors = List.unmodifiable([
      for (final c in prefs.getStringList(_savedColorsKey) ?? const <String>[])
        if (int.tryParse(c) case final v?) Color(v),
    ]);
    _strengths = {
      for (final f in CoverFilter.values) f: ?prefs.getDouble(_strengthKey(f)),
    };
    _coverPanel = prefs.getBool(_coverPanelKey) ?? _coverPanel;
    if (prefs.getStringList(_coverPanelPartsKey) case final names?) {
      final byPartName = CoverPanelPart.values.asNameMap();
      final known =
          prefs.getStringList(_coverPanelKnownPartsKey) ??
          [CoverPanelPart.lcd.name];
      _coverPanelParts = {
        for (final name in names) ?byPartName[name],
        for (final part in CoverPanelPart.values)
          if (!known.contains(part.name)) part,
      };
    }
    _coverPanelStart =
        CoverPanelStart.values.asNameMap()[prefs.getString(
          _coverPanelStartKey,
        )] ??
        _coverPanelStart;
    _playerBackground =
        PlayerBackground.values.asNameMap()[prefs.getString(
          _playerBackgroundKey,
        )] ??
        _playerBackground;
    notifyListeners();
    // A theme chosen when it was still part of the app: Dummify shows until it's here.
    unawaited(
      _restoreMissing({
        if (lightId != null && _byId(availableLight, lightId) == null) lightId,
        if (darkId != null && _byId(availableDark, darkId) == null) darkId,
      }),
    );
  }

  static ThemeFile? _parse(String raw) {
    try {
      return ThemeFile.parse(raw);
    } catch (e) {
      debugPrint('Reading a downloaded theme failed: $e');
      return null;
    }
  }

  static List<ThemeFile> _sorted(List<ThemeFile> files) => List.unmodifiable(
    files..sort((a, b) => compareNames(a.def.name, b.def.name)),
  );

  static AppThemeDef? _byId(List<AppThemeDef> themes, String? id) =>
      themes.where((t) => t.id == id).firstOrNull;

  Future<void> _restoreMissing(Set<String> ids) async {
    for (final id in ids) {
      try {
        final theme = await install(id);
        final dark = theme.brightness == Brightness.dark;
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getString(dark ? _darkKey : _lightKey) != id) continue;
        await (dark ? setDark(theme) : setLight(theme));
      } catch (e) {
        debugPrint('Restoring theme $id failed: $e');
      }
    }
  }

  Future<File> _themeFile(String id, String name) async =>
      File('${(await _storageRoot()).path}/theme_fonts/${id}__$name');

  /// Downloads a theme from GitHub, or a newer version of it, without choosing it.
  Future<AppThemeDef> install(String id, {ProgressValue? progress}) async {
    final fetched = await repository.fetchTheme(id, progress: progress);
    for (final MapEntry(key: name, value: bytes) in fetched.files.entries) {
      final file = await _themeFile(id, name);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
    }
    final theme = fetched.theme;
    _downloaded = _sorted([..._downloaded.where((f) => f.id != id), theme]);
    await _saveDownloaded();
    // A theme in use shows its new version at once, so a font family it now names must load
    // first (Linamp 5 changed both of its families).
    if (_dark.id == id || _light.id == id) await _loadFonts(theme.def);
    if (_dark.id == id) _dark = theme.def;
    if (_light.id == id) _light = theme.def;
    notifyListeners();
    return theme.def;
  }

  /// Takes a downloaded theme off the phone; if it was in use, Dummify takes its place.
  Future<void> remove(String id) async {
    final theme = _fileOf(id);
    if (theme == null) return;
    _downloaded = List.unmodifiable(_downloaded.where((f) => f.id != id));
    await _saveDownloaded();
    if (_dark.id == id) await setDark(dummifyTheme);
    if (_light.id == id) await setLight(dummifyLightTheme);
    notifyListeners();
    for (final name in theme.files) {
      try {
        await (await _themeFile(id, name)).delete();
      } catch (e) {
        debugPrint('Deleting a theme file failed: $e');
      }
    }
  }

  Future<void> _saveDownloaded() async =>
      (await SharedPreferences.getInstance()).setStringList(_downloadedKey, [
        for (final f in _downloaded) f.raw,
      ]);

  /// Without its files (or if they're damaged) the theme just shows in the system font.
  Future<void> _loadFonts(AppThemeDef def) async {
    final theme = _fileOf(def.id);
    if (theme == null) return;
    await Future.wait([
      _loadFamily(theme, def.fontFamily, theme.fonts),
      _loadFamily(theme, def.palette.lcdFontFamily, theme.lcdFonts),
    ]);
  }

  Future<void> _loadFamily(
    ThemeFile theme,
    String? family,
    List<String> files,
  ) async {
    if (family == null || files.isEmpty) return;
    // By its files too: a new version of a theme may add one to a family already loaded (Linamp
    // Pixel's bold).
    final key = '$family:${files.join(',')}';
    if (!_loadedFonts.add(key)) return;
    try {
      final loader = FontLoader(family);
      for (final name in files) {
        final bytes = await (await _themeFile(theme.id, name)).readAsBytes();
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
      }
      await loader.load();
    } catch (e) {
      _loadedFonts.remove(key);
      debugPrint('Loading the fonts of theme ${theme.id} failed: $e');
    }
  }

  /// The licences of downloaded themes' fonts, for Licencje bibliotek.
  Stream<LicenseEntry> licenses() async* {
    for (final theme in _downloaded) {
      final license = theme.license;
      if (license == null) continue;
      try {
        yield LicenseEntryWithLineBreaks([
          theme.def.fontFamily ?? theme.def.name,
        ], await (await _themeFile(theme.id, license)).readAsString());
      } catch (e) {
        debugPrint('Reading the licence of theme ${theme.id} failed: $e');
      }
    }
  }

  Future<void> setLight(AppThemeDef theme) async {
    await _loadFonts(theme);
    _light = theme;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(
      _lightKey,
      theme.id,
    );
  }

  Future<void> setDark(AppThemeDef theme) async {
    await _loadFonts(theme);
    _dark = theme;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(_darkKey, theme.id);
  }

  Future<void> setDarkMode(bool value) async {
    _darkMode = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(_darkModeKey, value);
  }

  Future<void> setCoverFilter(CoverFilter filter) async {
    _coverFilter = filter;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(
      _coverFilterKey,
      filter.name,
    );
  }

  Future<void> setMonochromeColor(Color color) async {
    _monochromeColor = color.withValues(alpha: 1);
    notifyListeners();
    await (await SharedPreferences.getInstance()).setInt(
      _monochromeColorKey,
      _monochromeColor.toARGB32(),
    );
  }

  /// `null` goes back to the automatic background.
  Future<void> setMonochromeBackground(Color? color) async {
    _monochromeBackground = color?.withValues(alpha: 1);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    if (_monochromeBackground == null) {
      await prefs.remove(_monochromeBackgroundKey);
    } else {
      await prefs.setInt(
        _monochromeBackgroundKey,
        _monochromeBackground!.toARGB32(),
      );
    }
  }

  /// Puts [color] first among [savedColors] (the oldest drops off past the limit).
  Future<void> saveColor(Color color) => _setSavedColors(
    [
      color.withValues(alpha: 1),
      ..._savedColors.where((c) => c.toARGB32() != color.toARGB32()),
    ].take(maxSavedColors).toList(),
  );

  Future<void> forgetColor(Color color) => _setSavedColors([
    for (final c in _savedColors)
      if (c.toARGB32() != color.toARGB32()) c,
  ]);

  Future<void> _setSavedColors(List<Color> colors) async {
    _savedColors = List.unmodifiable(colors);
    notifyListeners();
    await (await SharedPreferences.getInstance()).setStringList(
      _savedColorsKey,
      [for (final c in colors) '${c.toARGB32()}'],
    );
  }

  Future<void> setFilterStrength(CoverFilter filter, double strength) async {
    final value = strength.clamp(0.0, 1.0);
    _strengths = {..._strengths, filter: value};
    notifyListeners();
    await (await SharedPreferences.getInstance()).setDouble(
      _strengthKey(filter),
      value,
    );
  }

  Future<void> setLatinNames(LatinNames value) async {
    _latinNames = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(
      _latinNamesKey,
      value.name,
    );
  }

  Future<void> setLyricsTransliteration(LyricsTransliteration value) async {
    _lyricsTransliteration = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(
      _lyricsTransliterationKey,
      value.name,
    );
  }

  Future<void> setTransliterationMethod(
    TransliterationMethod method,
    bool on,
  ) async {
    _transliterationMethods = on
        ? {..._transliterationMethods, method}
        : (_transliterationMethods.toSet()..remove(method));
    notifyListeners();
    await (await SharedPreferences.getInstance()).setStringList(
      _transliterationMethodsKey,
      [
        for (final m in TransliterationMethod.values)
          if (_transliterationMethods.contains(m)) m.name,
      ],
    );
  }

  Future<void> setUkrainianTransliteration(
    UkrainianTransliteration value,
  ) async {
    _ukrainianTransliteration = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(
      _ukrainianTransliterationKey,
      value.name,
    );
  }

  Future<void> setLanguageExcluded(String language, bool excluded) async {
    _excludedLanguages = excluded
        ? {..._excludedLanguages, language}
        : (_excludedLanguages.toSet()..remove(language));
    notifyListeners();
    await (await SharedPreferences.getInstance()).setStringList(
      _excludedLanguagesKey,
      _excludedLanguages.toList()..sort(),
    );
  }

  Future<void> setLanguage(String tag) async {
    _languageTag = tag;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(_languageKey, tag);
  }

  Future<void> setFollowSystem(bool value) async {
    _followSystem = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _followSystemKey,
      value,
    );
  }

  Future<void> setCoverPanel(bool value) async {
    _coverPanel = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _coverPanelKey,
      value,
    );
  }

  Future<void> setCoverPanelPart(CoverPanelPart part, bool shown) async {
    _coverPanelParts = shown
        ? {..._coverPanelParts, part}
        : ({..._coverPanelParts}..remove(part));
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_coverPanelPartsKey, [
      for (final p in _coverPanelParts) p.name,
    ]);
    await prefs.setStringList(_coverPanelKnownPartsKey, [
      for (final p in CoverPanelPart.values) p.name,
    ]);
  }

  Future<void> setCoverPanelStart(CoverPanelStart value) async {
    _coverPanelStart = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(
      _coverPanelStartKey,
      value.name,
    );
  }

  Future<void> setPlayerBackground(PlayerBackground value) async {
    _playerBackground = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(
      _playerBackgroundKey,
      value.name,
    );
  }
}

/// Makes the [ThemeController] reachable from any screen (e.g. "Ustawienia › Wygląd").
class ThemeScope extends InheritedNotifier<ThemeController> {
  const ThemeScope({
    super.key,
    required ThemeController super.notifier,
    required super.child,
  });

  static ThemeController of(BuildContext context) => maybeOf(context)!;

  /// `null` where no scope is set up (widget tests).
  static ThemeController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ThemeScope>()?.notifier;
}
