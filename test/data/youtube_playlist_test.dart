import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/text_normalizer.dart';
import 'package:music_database_app/src/data/youtube_playlist.dart';

void main() {
  test('playlist id from links and bare ids', () {
    expect(
      extractPlaylistId('https://www.youtube.com/playlist?list=PLabc_123-x'),
      'PLabc_123-x',
    );
    expect(
      extractPlaylistId(
        'https://youtube.com/watch?v=dQw4w9WgXcQ&list=PLq&index=2',
      ),
      'PLq',
    );
    expect(extractPlaylistId('  PLbare  '), 'PLbare');
    expect(extractPlaylistId('https://example.com/nothing'), isNull);
    expect(extractPlaylistId(''), isNull);
  });

  test('trailing junk phrases are cut, a title of nothing else stays', () {
    // MusicDatabase's test_an_anime_theme_named_by_its_place_in_the_show_is_junk.
    expect(
      stripTrailingJunkSuffix('The Real Folk Blues ending theme'),
      'The Real Folk Blues',
    );
    expect(stripTrailingJunkSuffix('Tank! - Opening Theme'), 'Tank!');
    expect(stripTrailingJunkSuffix('Song Music Video Official Audio'), 'Song');
    expect(stripTrailingJunkSuffix('Lonely full song'), 'Lonely');
    expect(stripTrailingJunkSuffix('Ending Theme'), 'Ending Theme');
    expect(stripTrailingJunkSuffix('HD'), 'HD');
    expect(stripTrailingJunkSuffix('Opening Night'), 'Opening Night');
  });

  group('parseYouTubeTrack', () {
    test('an anime theme named by its place in the show loses it', () {
      expect(
        parseYouTubeTrack(
          'Cowboy Bebop - The Real Folk Blues ending theme',
          'anime fan',
        ),
        (artist: 'Cowboy Bebop', title: 'The Real Folk Blues'),
      );
      expect(parseYouTubeTrack('SEATBELTS - Tank! (Opening Theme)', 'x'), (
        artist: 'SEATBELTS',
        title: 'Tank!',
      ));
    });

    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel);

    test('an event\'s "<event year> | <artist> | <song> | <channel>"', () {
      expect(
        p(
          'FRYDERYKI 2018 | Daria Zawiałow & Krzysztof Zalewski | '
              'Malinowy chruśniak + Polsko | Gala Fryderyk',
          'Gala Fryderyk',
        ),
        (
          artist: 'Daria Zawiałow & Krzysztof Zalewski',
          title: 'Malinowy chruśniak + Polsko',
        ),
      );
      expect(p('Opole 2017 | Kayah | Testosteron', 'TVP'), (
        artist: 'Kayah',
        title: 'Testosteron',
      ));
      // No year in the first part, or not three parts: still a "| suffix".
      expect(p('Testosteron | Kayah | TVP Rozrywka', 'x'), (
        artist: 'x',
        title: 'Testosteron',
      ));
      expect(p('Live 2018 | Kayah | Testosteron | Opole', 'TVP'), (
        artist: 'TVP',
        title: 'Live 2018',
      ));
    });

    test('"Artist - Title" with junk brackets, hashtags and a pipe suffix', () {
      expect(
        p(
          'Dawid Podsiadło - Małomiasteczkowy (Official Video)',
          'Dawid Podsiadło',
        ),
        (artist: 'Dawid Podsiadło', title: 'Małomiasteczkowy'),
      );
      expect(
        p('OMNIMAR - The Matrix (Official Video) | darkTunes Music Group', 'x'),
        (artist: 'OMNIMAR', title: 'The Matrix'),
      );
      expect(p('Voo Voo - Nocą (Official Audio) #Zostańwdomu', 'Voo Voo'), (
        artist: 'Voo Voo',
        title: 'Nocą',
      ));
      expect(p('Kult - Arahja (2019) [HD]', 'Kult'), (
        artist: 'Kult',
        title: 'Arahja',
      ));
    });

    test('Topic channels: the channel is the artist', () {
      expect(p('Małomiasteczkowy', 'Dawid Podsiadło - Topic'), (
        artist: 'Dawid Podsiadło',
        title: 'Małomiasteczkowy',
      ));
    });

    test('a title that is only a hashtag keeps its word', () {
      expect(p('#Życzliwość', 'Karaś/Rogucki - Topic'), (
        artist: 'Karaś/Rogucki',
        title: 'Życzliwość',
      ));
    });

    test('no separator: the channel (without VEVO) is the artist', () {
      expect(p('Mr. Vain (Original Radio Edit)', 'CultureBeatVEVO'), (
        artist: 'CultureBeat',
        title: 'Mr. Vain',
      ));
    });

    test('junk only after the separator: the left part by the channel', () {
      expect(p('Glow - Lyric Video (English / French)', 'Attic Ocean'), (
        artist: 'Attic Ocean',
        title: 'Glow',
      ));
      expect(p('Pidvalia - Official Music Video', 'DakhaBrakhaVEVO'), (
        artist: 'DakhaBrakha',
        title: 'Pidvalia',
      ));
      expect(p('Attic Ocean - Glow', 'Attic Ocean'), (
        artist: 'Attic Ocean',
        title: 'Glow',
      ));
      // The channel's own name on the left is the artist, even before a junk-looking title.
      expect(p('India.Arie - Video', 'India.Arie'), (
        artist: 'India.Arie',
        title: 'Video',
      ));
    });

    test(
      '"Artist- Title" with the dash glued to the artist; quotes dropped',
      () {
        expect(p("Renata Przemyk- ''Aniolek''", 'ilona117'), (
          artist: 'Renata Przemyk',
          title: 'Aniolek',
        ));
        expect(p('Kult - „Arahja”', 'Kult'), (artist: 'Kult', title: 'Arahja'));
        // Not a dash inside a word.
        expect(p('Jean-Michel Jarre', 'x'), (
          artist: 'x',
          title: 'Jean-Michel Jarre',
        ));
      },
    );

    test('real versions are kept', () {
      expect(
        p('Björk - Army of Me (Sucker Punch Remix) [From Sucker Punch]', 'x'),
        (artist: 'Björk', title: 'Army of Me (Sucker Punch Remix)'),
      );
      expect(p('Merk & Kremont - Sad Story (Out of Luck) (Lyric Video)', 'x'), (
        artist: 'Merk & Kremont',
        title: 'Sad Story (Out of Luck)',
      ));
      // A version's bracket stays whole, its year and "Video" too.
      expect(
        p(
          'Dawid Podsiadło i Kaśka Sochacka - samoloty (Live @ Odra, Wrocław / ZORZA 2025)',
          'Dawid Podsiadło',
        ),
        (
          artist: 'Dawid Podsiadło i Kaśka Sochacka',
          title: 'samoloty (Live @ Odra, Wrocław / ZORZA 2025)',
        ),
      );
      expect(
        p(
          'Kwiat Jabłoni - Dziś późno pójdę spać (Official Acoustic Live Video)',
          'x',
        ),
        (
          artist: 'Kwiat Jabłoni',
          title: 'Dziś późno pójdę spać (Official Acoustic Live Video)',
        ),
      );
      expect(p('Kwiat Jabłoni - Dziś późno pójdę spać (2019)', 'x'), (
        artist: 'Kwiat Jabłoni',
        title: 'Dziś późno pójdę spać',
      ));
    });
  });

  group('the playlist "Download (2018.10)" (2026-12-01)', () {
    ({String artist, String title}) p(
      String title,
      String channel, [
      String? Function(String name)? artistNamed,
    ]) => parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('a title in quotes beside its artist', () {
      expect(
        p(
          '"Refugee" - Tom Petty & The Heartbreakers - DAMN THE TORPEDOES',
          'Jaqueline Miles',
        ),
        (artist: 'Tom Petty & The Heartbreakers', title: 'Refugee'),
      );
      expect(p('"Refugee" - Tom Petty', 'x'), (
        artist: 'Tom Petty',
        title: 'Refugee',
      ));
      expect(p('Maciek Balcar "Wojna" - oficjalny teledysk', 'Maciek Balcar'), (
        artist: 'Maciek Balcar',
        title: 'Wojna',
      ));
      expect(p('Hiroshi Yoshimura "GREEN" (1986)', 'Cosmic Pickle'), (
        artist: 'Hiroshi Yoshimura',
        title: 'GREEN',
      ));
      // Not a name before the quotes, or more after them: as before.
      expect(p('Ballad of "Mack the Knife"', 'x'), (
        artist: 'x',
        title: 'Ballad of Mack the Knife',
      ));
      expect(p('Dwayne "The Rock" Johnson - Face Off', 'x'), (
        artist: 'Dwayne "The Rock" Johnson',
        title: 'Face Off',
      ));
      expect(p('Kult - „Arahja”', 'Kult'), (artist: 'Kult', title: 'Arahja'));
    });

    test('a compilation named first', () {
      expect(p('Fifa 2000 Soundtrack - Gay Dad - Joy!', 'Technotano'), (
        artist: 'Gay Dad',
        title: 'Joy!',
      ));
      expect(p('Tekken 5 OST - Moonlit Wilderness', 'x'), (
        artist: 'Tekken 5 OST',
        title: 'Moonlit Wilderness',
      ));
    });

    test('the artist after a pipe, made of the channel\'s words', () {
      expect(
        p(
          'Hab ne Tante aus Marokko - Kinderlieder zum Mitsingen | Sing '
              'Kinderlieder',
          'Sing mit mir - Kinderlieder',
        ),
        (artist: 'Sing Kinderlieder', title: 'Hab ne Tante aus Marokko'),
      );
      // A song title after the dash: the pipe is a label's suffix as before.
      expect(
        p(
          'Dawid Podsiadło - Małomiasteczkowy | Sony Music',
          'Sony Music Poland',
        ),
        (artist: 'Dawid Podsiadło', title: 'Małomiasteczkowy'),
      );
    });

    test('a cover the channel plays, described after the dash', () {
      expect(
        p(
          'Black Hole Sun - Vintage Soundgarden Cover ft. Haley Reinhart',
          'PostmodernJukebox',
        ),
        (
          artist: 'PostmodernJukebox feat. Haley Reinhart',
          title: 'Black Hole Sun',
        ),
      );
      expect(
        p(
          "Careless Whisper - Vintage 1930's Jazz Wham! Cover feat. Robyn "
              'Adele Anderson & Dave Koz',
          'PostmodernJukebox',
          (name) => name == 'Wham!' ? 'Wham!' : null,
        ),
        (
          artist: 'PostmodernJukebox feat. Robyn Adele Anderson & Dave Koz',
          title: 'Careless Whisper (Wham! cover)',
        ),
      );
      // "Artist - Title Cover" stays as it was.
      expect(p('Radiohead - Creep Cover', 'Jan'), (
        artist: 'Radiohead',
        title: 'Creep Cover',
      ));
      expect(
        p('Radiohead - Creep Cover ft. Ola', 'Jan', (name) {
          return name == 'Radiohead' ? 'Radiohead' : null;
        }),
        (artist: 'Radiohead', title: 'Creep Cover ft. Ola'),
      );
    });

    test('the channel naming itself at the end', () {
      expect(
        p(
          'Orkestra Obsolete play Blue Monday using 1930s instruments - BBC '
              'Arts',
          'BBC',
        ),
        (artist: 'Orkestra Obsolete', title: 'Blue Monday'),
      );
      expect(p('Kayah - Testosteron - TVP Rozrywka', 'TVP'), (
        artist: 'Kayah',
        title: 'Testosteron',
      ));
      expect(p('Glow - Attic Ocean', 'Attic Ocean'), (
        artist: 'Attic Ocean',
        title: 'Glow',
      ));
      // Two words after the channel's name: a title.
      expect(p('Kayah - TVP Big Hit Song', 'TVP'), (
        artist: 'Kayah',
        title: 'TVP Big Hit Song',
      ));
    });
  });

  group('the playlist "Preuzeti (2018.05)"', () {
    String? artistNamed(String name) => const {
      'general woo': 'General Woo',
      'lona': 'Łona',
      'the cure': 'The Cure',
      'paramore': 'Paramore',
      'fisz': 'Fisz',
      'soulsearchanddestroy': 'SoulSearchAndDestroy',
    }[normalizeForSearch(name)];
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('a dash inside a bracket does not split', () {
      expect(
        p(
          'Summer Paradise (Future Funk - Vaporwave - Electronic Mix)',
          'SoulSearchAndDestroy',
        ),
        (
          artist: 'SoulSearchAndDestroy',
          title: 'Summer Paradise (Future Funk - Vaporwave - Electronic Mix)',
        ),
      );
    });

    test('" -- " splits first; a track number and the label go', () {
      expect(
        p(
          '18.White House Records & Fisz -- Na sznurowadle - KODEX',
          'White House Records',
        ),
        (artist: 'Fisz', title: 'Na sznurowadle'),
      );
      // Without the catalog too.
      expect(
        parseYouTubeTrack(
          '18.White House Records & Fisz -- Na sznurowadle - KODEX',
          'White House Records',
        ),
        (artist: 'Fisz', title: 'Na sznurowadle'),
      );
    });

    test('"Artist: Title" by the channel or a known artist', () {
      expect(p('Paramore: crushcrushcrush [OFFICIAL VIDEO]', 'Paramore'), (
        artist: 'Paramore',
        title: 'crushcrushcrush',
      ));
      expect(
        parseYouTubeTrack(
          "dylan.pl: Adam dał imiona zwierzętom (Bob Dylan's 'Man Gave Names "
              "to All the Animals')",
          'dylan.pl',
        ),
        (artist: 'dylan.pl', title: 'Adam dał imiona zwierzętom'),
      );
      // Any other colon stays in the title.
      expect(parseYouTubeTrack('Intro: The Beginning', 'Somebody'), (
        artist: 'Somebody',
        title: 'Intro: The Beginning',
      ));
    });

    test('producer and player credits go, a guest joins the artist', () {
      expect(
        p('KęKę - Nigdy ponad stan prod. Sergiusz', 'Takie Rzeczy Label'),
        (artist: 'KęKę', title: 'Nigdy ponad stan'),
      );
      expect(p('KęKę - Cesarz prod. Boryrobibity', 'Takie Rzeczy Label'), (
        artist: 'KęKę',
        title: 'Cesarz',
      ));
      expect(
        p(
          'KęKę - Brzmienie  gość Sarsa, prod. Sondr duet, gitara Paweł '
              'Smakulski',
          'Takie Rzeczy Label',
        ),
        (artist: 'KęKę feat. Sarsa', title: 'Brzmienie'),
      );
      expect(
        p(
          'Sarius - Przerywamy program - feat. O.S.T.R. & Hades - prod. DJ Eprom',
          'x',
        ),
        (artist: 'Sarius feat. O.S.T.R. & Hades', title: 'Przerywamy program'),
      );
      // "Prod" only as a whole word, and a feat. credit not set off by a dash stays.
      expect(p('The Prodigy - Firestarter', 'x'), (
        artist: 'The Prodigy',
        title: 'Firestarter',
      ));
      expect(p('Afina - Pay Your Respect ft. CJ Pitts', 'x'), (
        artist: 'Afina',
        title: 'Pay Your Respect ft. CJ Pitts',
      ));
    });

    test('a fan channel: the known artist the title starts with', () {
      expect(p('General Woo   U mom zivotu Official', 'Black Shadow'), (
        artist: 'General Woo',
        title: 'U mom zivotu',
      ));
      // Without the catalog the channel stays the artist, "Official" still goes.
      expect(
        parseYouTubeTrack(
          'General Woo   U mom zivotu Official',
          'Black Shadow',
        ),
        (artist: 'Black Shadow', title: 'General Woo U mom zivotu'),
      );
    });

    test('a title of only a known artist takes its hashtag', () {
      expect(p('Łona #hot16challenge #hot16', 'Dobrzewiesz Nagrania'), (
        artist: 'Łona',
        title: 'hot16challenge',
      ));
    });

    test(
      '"Cover by" names the performer; the original title in its alphabet goes',
      () {
        expect(
          p(
            'NARUTO SHIPPUDEN OP.16 - SILHOUETTE (シルエット)┃Cover by Raon Lee',
            'Raon',
          ),
          (artist: 'Raon', title: 'SILHOUETTE'),
        );
        expect(p('Creep | Cover by Somebody Else', 'covers channel'), (
          artist: 'Somebody Else',
          title: 'Creep',
        ));
        expect(p('The Cure - Lovesong (cover by Adele)', 'x'), (
          artist: 'Adele',
          title: 'Lovesong (The Cure cover)',
        ));
      },
    );

    test('"(… cover) by X" at the end: X performs it, the credit stays', () {
      expect(p('Ona tańczy dla mnie (jazz cover) by CeZik', 'CeZik'), (
        artist: 'CeZik',
        title: 'Ona tańczy dla mnie (jazz cover)',
      ));
      // Without a cover credit "by" is the title's.
      expect(p('Stand by Me', 'Ben E. King'), (
        artist: 'Ben E. King',
        title: 'Stand by Me',
      ));
      expect(p('Ben E. King - Stand by Me (Live)', 'x'), (
        artist: 'Ben E. King',
        title: 'Stand by Me (Live)',
      ));
      expect(p('Songs - Written by Someone', 'x'), (
        artist: 'Songs',
        title: 'Written by Someone',
      ));
    });

    test('a bracket right after the artist at the start is its logo', () {
      expect(p('alt-J (∆) Breezeblocks', 'alt-J'), (
        artist: 'alt-J',
        title: 'Breezeblocks',
      ));
    });

    test('several artists between pipes, and a cover medley as it reads', () {
      expect(
        p(
          'The Cure | Talk Talk | Foghorn - muzyka na jesień',
          'Kawa i Awangarda',
        ),
        (artist: 'The Cure, Talk Talk, Foghorn', title: 'muzyka na jesień'),
      );
      expect(
        p('a-ha - Take On Me in 20 Styles ft. Seth Everman', 'Anthony Vincent'),
        (artist: 'a-ha', title: 'Take On Me in 20 Styles ft. Seth Everman'),
      );
    });
  });

  group('the playlist "Скачать (2018.06)"', () {
    String? artistNamed(String name) => const {
      'nipplepeople': 'Nipplepeople',
      'yeye': 'YeYe',
    }[normalizeForSearch(name)];
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('the channel\'s name in front, credits after the junk bracket', () {
      expect(
        p(
          'nipplepeople FRKA (Official video), Kire Mitrev, Slavica Maras',
          'nipplepeople',
        ),
        (artist: 'nipplepeople', title: 'FRKA'),
      );
      expect(
        parseYouTubeTrack(
          'Nipplepeople - FRKA (Official video), Kire Mitrev, Slavica Maras',
          'x',
        ),
        (artist: 'Nipplepeople', title: 'FRKA'),
      );
      // Not after a bracket that is part of the title, nor a version's.
      expect(p('Grad (Zagreb), Split, Rijeka', 'nipplepeople'), (
        artist: 'nipplepeople',
        title: 'Grad (Zagreb), Split, Rijeka',
      ));
      expect(p('Nipplepeople - FRKA (Live), Tvornica', 'x'), (
        artist: 'Nipplepeople',
        title: 'FRKA (Live), Tvornica',
      ));
    });

    test('full-width junk brackets go, as ASCII ones do', () {
      expect(p('ゆらゆら（Official Music Video）', 'YeYe'), (
        artist: 'YeYe',
        title: 'ゆらゆら',
      ));
      // "［MV］" is junk too since the playlist of 2026-12-18 ("[PV]").
      expect(p('YeYe - ゆらゆら［MV］（Official Video）', 'x'), (
        artist: 'YeYe',
        title: 'ゆらゆら',
      ));
      expect(p('YeYe - ゆらゆら（Live）', 'x'), (
        artist: 'YeYe',
        title: 'ゆらゆら（Live）',
      ));
      expect(titlesToMatch('ゆらゆら（Official Music Video）').last, 'ゆらゆら');
    });
  });

  group('the playlist of 2026-12-02', () {
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel);

    test('a "- Topic" channel names the artist, its title is the whole '
        'title, dash and all', () {
      expect(p('В Питере — пить', 'Ленинград - Topic'), (
        artist: 'Ленинград',
        title: 'В Питере — пить',
      ));
    });

    test('a release year, "(Audio 1994)" and the dash they leave go', () {
      expect(p('Bijelo dugme - Đurđevdan - (Audio 1994)', 'x'), (
        artist: 'Bijelo dugme',
        title: 'Đurđevdan',
      ));
      expect(p('Goran Bregović - Kalashnjikov - (audio) - 1995', 'x'), (
        artist: 'Goran Bregović',
        title: 'Kalashnjikov',
      ));
      expect(p('Enes Begovic - Bosanac - (Audio 1991)', 'x'), (
        artist: 'Enes Begovic',
        title: 'Bosanac',
      ));
      expect(p('Enes Begovic - Bosanac (HQ) - 1991', 'x'), (
        artist: 'Enes Begovic',
        title: 'Bosanac',
      ));
      // A year that is the whole title, or not after a dash, stays.
      expect(p('Smashing Pumpkins - 1979', 'x').title, '1979');
      expect(p('Kult - Arahja 1987', 'x').title, 'Arahja 1987');
      expect(
        p('Kult - Arahja - (Live 1987)', 'x').title,
        'Arahja - (Live 1987)',
      );
    });

    test('block-letter art around the title goes', () {
      expect(p('█▬█ █ ▀█▀ Bijelo dugme - Đurđevdan █▬█ █ ▀█▀', 'Balkan Hits'), (
        artist: 'Bijelo dugme',
        title: 'Đurđevdan',
      ));
      expect(
        withoutEmoji('█▬█ █ ▀█▀ Bijelo dugme - Đurđevdan'),
        'Bijelo dugme - Đurđevdan',
      );
      // "┃" (box drawing) is a pipe, not art.
      expect(withoutEmoji('SILHOUETTE┃Cover'), 'SILHOUETTE┃Cover');
    });

    test(
      'a collaborator glued before the title with a dash joins the artist',
      () {
        expect(p('Kayah - Bregovic -Byłam Różą', 'x'), (
          artist: 'Kayah feat. Bregovic',
          title: 'Byłam Różą',
        ));
        expect(gluedCollaborator('Bregovic -Byłam Różą'), (
          guest: 'Bregovic',
          title: 'Byłam Różą',
        ));
        // Not a version, junk, a spaced or a glued-left dash, a lowercase start or a long phrase.
        for (final title in [
          'Testosteron -Remix',
          'Testosteron -Live',
          'Testosteron -Official Video',
          'Testosteron - Remix',
          'Testosteron- Byłam',
          'Testosteron -byłam',
          'Ala ma kota i psa -Byłam',
          'Byłam Różą',
        ]) {
          expect(gluedCollaborator(title), isNull, reason: title);
        }
        // A channel's upload names no artist in the title: nothing to join.
        expect(p('Bregovic -Byłam Różą', 'Fan').artist, 'Fan');
      },
    );

    test('stored titles: matched and asked for without the junk', () {
      expect(titlesToMatch('Đurđevdan - (Audio 1994)').last, 'Đurđevdan');
      expect(
        titlesToMatch('Kalashnjikov - (audio) - 1995').last,
        'Kalashnjikov',
      );
      expect(titlesToMatch('Bosanac -').last, 'Bosanac');
      expect(titlesToMatch('Verujem ne verujem -').last, 'Verujem ne verujem');
      expect(titlesToMatch('Bregovic -Byłam Różą').last, 'Byłam Różą');
      expect(titlesToMatch('█▬█ █ ▀█▀ Đurđevdan █▬█ █ ▀█▀').last, 'Đurđevdan');
      expect(
        titlesToMatch('Дикі танці (Full Ukrainian Version)').last,
        'Дикі танці',
      );
      expect(titlesToMatch('Дикі танці (Full Version)').last, 'Дикі танці');
      expect(titlesToMatch('Дикі танці (Ukrainian Version)'), [
        'Дикі танці (Ukrainian Version)',
      ]);
      expect(requestTitleOfVideo('Đurđevdan - (Audio 1994)'), 'Đurđevdan');
      expect(
        requestTitleOfVideo('Kalashnjikov - (audio) - 1995'),
        'Kalashnjikov',
      );
      expect(requestTitleOfVideo('Bosanac -'), 'Bosanac');
      expect(requestTitleOfVideo('Bosanac - (Audio 1991)'), 'Bosanac');
      expect(requestTitleOfVideo('Verujem ne verujem -'), 'Verujem ne verujem');
      expect(requestTitleOfVideo('Đurđevdan (HQ)'), 'Đurđevdan');
      expect(requestTitleOfVideo('█▬█ █ ▀█▀ Đurđevdan █▬█ █ ▀█▀'), 'Đurđevdan');
      expect(requestTitleOfVideo('Bosanac (Live)'), 'Bosanac (Live)');
      expect(requestTitleOfVideo('1995'), '1995');
    });
  });

  test('titlesToMatch: junk a stored title still has, cut for matching', () {
    List<String> t(String title) => titlesToMatch(title);
    expect(t('I Follow Rivers (Original)').last, 'I Follow Rivers');
    expect(t('Pokito a Poko ((Videoclip))').last, 'Pokito a Poko');
    expect(t('Bloom lyrics').last, 'Bloom');
    expect(t('Czarne lustra prod. White House').last, 'Czarne lustra');
    expect(
      t('Got My Mind Set On You (Version II)').last,
      'Got My Mind Set On You',
    );
    expect(t('Brzmienie gość Sarsa').last, 'Brzmienie feat. Sarsa');
    // The title as it is first; versions and edits stay.
    expect(t('Bloom lyrics').first, 'Bloom lyrics');
    expect(t('Boję się (Live)'), ['Boję się (Live)']);
    expect(t('Boję się (Radio Edit)'), ['Boję się (Radio Edit)']);
    expect(t('Lyrics'), ['Lyrics']);
    // Upload junk from the playlist "Download (2018.10)".
    expect(t('platt opus.wmv').last, 'platt opus');
    expect(t('Fast Car Lyrics.').last, 'Fast Car');
    expect(t('Sing For Absolution - Video').last, 'Sing For Absolution');
    expect(t('In The Air Tonight [HD Upgrade]').last, 'In The Air Tonight');
    expect(t('MYRTLE {Official Music Video}').last, 'MYRTLE');
    expect(t('Home Video'), ['Home Video'], reason: 'no separator before it');
    expect(t('Wish You Were Here {Live}').last, 'Wish You Were Here (Live)');
  });

  group('the playlist "ффф (2020-02)" (2026-12-11)', () {
    String? artistNamed(String name) => const {
      'мроя': 'Мроя',
      'tangerine dream': 'Tangerine Dream',
      'rusty draper': 'Rusty Draper',
      'duke ellington': 'Duke Ellington',
      'ana vidovic': 'Ana Vidović',
    }[normalizeForSearch(name)];
    ({String artist, String title}) parse(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('a number is no hashtag', () {
      expect(parse('James Gang - Funk #49', 'Libertine62'), (
        artist: 'James Gang',
        title: 'Funk #49',
      ));
      expect(parseYouTubeTrack('Łona #hot16challenge', 'x').title, 'Łona');
    });

    test('a band in quotes; a radio station in quotes before the artist', () {
      expect(parse('"Мроя" - Я - рок-музыкант (1993)', 'secondbelarus'), (
        artist: 'Мроя',
        title: 'Я - рок-музыкант',
      ));
      expect(
        parse(
          'GTA 4 "The Journey" - Tangerine Dream - Remote Viewing',
          'TheRadioGta',
        ),
        (artist: 'Tangerine Dream', title: 'Remote Viewing'),
      );
      // Without a known artist after it, the quotes stay the song.
      expect(
        parse('Maciek Balcar "Wojna" - oficjalny teledysk', 'x').title,
        'Wojna',
      );
    });

    test('"Title - Artist" with a nickname or a singer "with" the band', () {
      expect(parse("Held for Questioning - Farrell ''Rusty'' Draper", 'P2T2'), (
        artist: 'Rusty Draper',
        title: 'Held for Questioning',
      ));
      expect(
        parse(
          "It Don't Mean a Thing - Duke Ellington with Ivie Anderson",
          'P2T2',
        ),
        (
          artist: 'Duke Ellington with Ivie Anderson',
          title: "It Don't Mean a Thing",
        ),
      );
      expect(nicknameReadings("Farrell ''Rusty'' Draper"), [
        'Farrell Draper',
        'Rusty Draper',
      ]);
      expect(nicknameReadings('Rusty Draper'), isEmpty);
    });

    test('a self-titled release keeps its name; "<artist> plays <title>"', () {
      expect(
        parseYouTubeTrack(
          'Skinshape - Skinshape LP [Full Album]',
          'Melting Records',
        ).title,
        'Skinshape LP [Full Album]',
      );
      expect(
        parse(
          'Ana Vidovic plays Asturias by Isaac Albéniz on a Jim Redgate classical guitar',
          'SiccasGuitars',
        ),
        (
          artist: 'Ana Vidović',
          title: 'Asturias by Isaac Albéniz on a Jim Redgate classical guitar',
        ),
      );
    });

    test('titlesToMatch and full releases', () {
      expect(
        titlesToMatch('wanted dead or alive WITH LYRICS'),
        contains('wanted dead or alive'),
      );
      expect(
        titlesToMatch('One Vision (Extended) 1985'),
        contains('One Vision (Extended)'),
      );
      expect(
        titlesToMatch('Мы выйдзем шчыльными радами [Рус суб / Eng subs]'),
        contains('Мы выйдзем шчыльными радами'),
      );
      expect(
        titlesToMatch('Wszystko, czego dziś chcę (z serialu Rojst na Showmax)'),
        contains('Wszystko, czego dziś chcę'),
      );
      expect(
        titlesToMatch(r'МУРЫ \\ Dzmitry Vaiciushkevich: Walls'),
        contains('МУРЫ'),
      );
      expect(
        titlesToMatch("'Step Out' The Secret Life Of Walter Mitty Soundtrack"),
        contains('Step Out'),
      );
      expect(titlesToMatch('10-Nienawisć'), contains('Nienawisć'));
      expect(titlesToMatch('Disc 1 [06] Etna Boogie'), contains('Etna Boogie'));
      expect(titlesToMatch('99 Luftballons'), ['99 Luftballons']);
      expect(
        withoutFullReleaseMarker("What's Paradise (Full Album)"),
        "What's Paradise",
      );
      expect(withoutFullReleaseMarker('Gaijin 外人 - [ Full LP ]'), 'Gaijin 外人');
      expect(
        withoutFullReleaseMarker('Feng Suave EP (2017 - Full EP Stream)'),
        'Feng Suave EP',
      );
      expect(
        withoutFullReleaseMarker('TURRITOPSIS NUTRICULA - FULL ALBUM [PART I]'),
        'TURRITOPSIS NUTRICULA',
      );
      expect(withoutFullReleaseMarker('Full Album'), isNull);
      expect(withoutFullReleaseMarker('Fullness'), isNull);
    });
  });

  test('titleCoreKey: a release year at the end goes', () {
    expect(titleCoreKey('SKALINADA 1986'), titleCoreKey('Skalinada'));
    expect(titleCoreKey('Taniec Eleny 1997r'), 'taniec eleny');
    expect(titleCoreKey('One Vision (Extended) 1985'), isNull);
    expect(titleCoreKey('1979'), '1979');
    expect(
      titleCoreKey("Party Like It's 1999"),
      titleCoreKey("Party Like It's 1999"),
    );
  });

  test('playlist "Nowa rzeczywistość": what matching cuts, the uploader\'s '
      'words before an artist', () {
    // Release versions, a bracketed year and "Musikvideo", a year before the title, a label's
    // catalogue number.
    expect(
      titlesToMatch('I Wanna Be Your Lover (Single Version)'),
      contains('I Wanna Be Your Lover'),
    );
    expect(
      titlesToMatch('I Wanna Be Your Lover (Original Version)'),
      contains('I Wanna Be Your Lover'),
    );
    expect(
      titlesToMatch('I Wanna Be Your Lover (Radio Edit)'),
      isNot(contains('I Wanna Be Your Lover')),
    );
    expect(
      titlesToMatch('? Fragezeichen [1984] [Musikvideo]'),
      contains('? Fragezeichen'),
    );
    expect(titlesToMatch('1984 - Tora Tora Tora'), contains('Tora Tora Tora'));
    expect(titlesToMatch('1984 - 1985'), contains('1984 - 1985'));
    expect(titlesToMatch('Believe Zero056'), contains('Believe'));
    expect(titlesToMatch('Blink 182'), ['Blink 182']);
    // A title that is only a bracket is the bracket.
    expect(titleCoreKey('? (Fragezeichen)'), 'fragezeichen');
    expect(titleCoreKey('(Live)'), isNull);
    expect(
      withoutFullReleaseMarker('Kokou no Gadan [Album]'),
      'Kokou no Gadan',
    );
    expect(withoutFullReleaseMarker('[Album]'), isNull);
    expect(withoutFullReleaseMarker('Album'), isNull);
    // "new video by X".
    expect(
      parseYouTubeTrack(
        '"Minsk-Mensk" - new video by N.R.M.',
        'Thomas Nordanstad',
      ),
      (artist: 'N.R.M.', title: 'Minsk-Mensk'),
    );
    expect(withoutUploaderPhrase('Official video by Kult'), 'Kult');
    expect(withoutUploaderPhrase('Video by'), isNull);
    expect(withoutUploaderPhrase('Videoman'), isNull);
  });

  test('parts between bullets: the channel\'s name or a known artist', () {
    // Playlist "ダウンロード" (2026-12-16).
    expect(
      parseYouTubeTrack(
        '• WOLNYM TEMPEM • Agnieszka Musiał • błogo',
        'Agnieszka Musiał',
      ),
      (artist: 'Agnieszka Musiał', title: 'WOLNYM TEMPEM'),
    );
    expect(
      parseYouTubeTrack(
        'Agnieszka Musiał · Wolnym tempem · Błogo',
        'some fan',
        artistNamed: (n) => n == 'Agnieszka Musiał' ? n : null,
      ),
      (artist: 'Agnieszka Musiał', title: 'Wolnym tempem'),
    );
    expect(bulletedTitle('• Nothing • to see • here', 'some fan'), isNull);
    // Catalan's "l·l" is no separator.
    expect(bulletedTitle('Col·lecció', 'Col'), isNull);
  });

  test('titleCoreKey: the loosest key, none when a bracket keeps it apart', () {
    expect(titleCoreKey('The Foggy Dew'), 'foggy dew');
    expect(titleCoreKey('Sound & Color'), titleCoreKey('Sound And Color'));
    expect(titleCoreKey('Ill Ray (The King)'), 'ill ray');
    expect(titleCoreKey('Song (Remastered)'), 'song');
    expect(titleCoreKey('Song (Bonus track)'), 'song');
    expect(titleCoreKey('The'), 'the');
    expect(titleCoreKey('I'), 'i');
    for (final apart in [
      'Song (Live)',
      'Song (Acoustic)',
      'Song (Cid Rim Remix)',
      'Song - Live at Wembley',
      'Song (Radio Edit)',
      'Song (Radiohead cover)',
      'Migration (Full Album)',
    ]) {
      expect(titleCoreKey(apart), isNull, reason: apart);
    }
  });

  group('emoji', () {
    // Found reviewing the phone's requests on 2026-11-25: the emoji went into the title.
    test('are dropped from the title, with their variation selectors', () {
      expect(
        parseYouTubeTrack(
          'ADHD – Dzieci Burzy z Salki ⚡🌩️ | LIVE',
          'Zespół ADHD',
        ),
        // A version after the pipe is the song's (playlist "Pidvallia", 2026-12-20).
        (artist: 'ADHD', title: 'Dzieci Burzy z Salki (LIVE)'),
      );
      expect(parseYouTubeTrack('ADHD - Apokalipsa 🔥', 'Zespół ADHD'), (
        artist: 'ADHD',
        title: 'Apokalipsa',
      ));
    });

    test('are dropped from the artist and from inside a bracket', () {
      expect(parseYouTubeTrack('🔥 Kult 🔥 - Arahja (Remix 👨‍👩‍👧)', 'Fan'), (
        artist: 'Kult',
        title: 'Arahja (Remix)',
      ));
      expect(parseYouTubeTrack('Arahja 🇵🇱 1️⃣', 'Kult - Topic'), (
        artist: 'Kult',
        title: 'Arahja',
      ));
    });

    test('letters of other scripts and ordinary punctuation stay', () {
      for (final title in [
        'Кино - Группа крови',
        '米津玄師 - ピースサイン',
        '아이유 - 밤편지',
        'Café Tacvba - Eres!',
        'Artist - Rock & Roll™ ↔ Ünïcödé, (Live)',
      ]) {
        expect(withoutEmoji(title), title);
      }
      expect(parseYouTubeTrack('Кино - Группа крови ⭐', 'Fan'), (
        artist: 'Кино',
        title: 'Группа крови',
      ));
      expect(parseYouTubeTrack('米津玄師 - ピースサイン 🎵', 'Fan'), (
        artist: '米津玄師',
        title: 'ピースサイン',
      ));
      // A joiner between letters is a script's, not an emoji's (Malayalam).
      expect(withoutEmoji('ന്\u200Dറെ 😀'), 'ന്\u200Dറെ');
    });

    test('a title of nothing but emoji stays as it was', () {
      expect(withoutEmoji('🔥🔥'), '');
      expect(parseYouTubeTrack('🔥🔥', 'Kult - Topic').title, '🔥🔥');
    });

    test('a stored track title loses them in its request', () {
      expect(
        requestTitleOfVideo('Dzieci Burzy z Salki ⚡🌩️'),
        'Dzieci Burzy z Salki',
      );
      expect(requestTitleOfVideo('Группа крови'), 'Группа крови');
    });
  });

  group('channelVideoReadings', () {
    String? artistNamed(String name) => const {
      'renata przemyk': 'Renata Przemyk',
      'smith burrows': 'Smith & Burrows',
      'renata': 'Renata',
      'lona': 'Łona',
      'webber': 'Webber',
    }[normalizeForSearch(name)];

    test('the title starting with an artist music.db knows, longest first', () {
      expect(
        channelVideoReadings(
          'renata przemyk bo jesli tak ma byc',
          'thericeburner',
          artistNamed,
        ),
        [
          (artist: 'Renata Przemyk', title: 'bo jesli tak ma byc'),
          (artist: 'Renata', title: 'przemyk bo jesli tak ma byc'),
        ],
      );
      // A whole name only, and a title left after it.
      expect(channelVideoReadings('renata przemykowa', 'x', artistNamed), [
        (artist: 'Renata', title: 'przemykowa'),
      ]);
      expect(channelVideoReadings('Renata Przemyk', 'x', artistNamed), [
        (artist: 'Renata', title: 'Przemyk'),
      ]);
    });

    test('past a second artist joined to the first', () {
      expect(
        channelVideoReadings(
          'Łona i Webber Wyślij sobie pocztówkę',
          'Dobrzewiesz Nagrania',
          artistNamed,
        ),
        [
          (artist: 'Łona', title: 'Wyślij sobie pocztówkę'),
          (artist: 'Łona', title: 'i Webber Wyślij sobie pocztówkę'),
        ],
      );
      // A joining word only between two names music.db knows.
      expect(channelVideoReadings('Łona i ja na rowerze', 'x', artistNamed), [
        (artist: 'Łona', title: 'i ja na rowerze'),
      ]);
    });

    test('the artist in a trailing bracket', () {
      expect(
        channelVideoReadings(
          'Wonderful Life (Smith & Burrows)',
          'Peaky Blinders',
          artistNamed,
        ),
        [(artist: 'Smith & Burrows', title: 'Wonderful Life')],
      );
      expect(
        channelVideoReadings('Wonderful Life (Acoustic)', 'x', artistNamed),
        isEmpty,
      );
    });

    test('nothing when the title names its artist itself', () {
      expect(
        channelVideoReadings(
          'Renata Przemyk - Bo jeśli tak ma być',
          'thericeburner',
          artistNamed,
        ),
        isEmpty,
      );
      expect(
        channelVideoReadings(
          'Renata Przemyk bo',
          'Renata - Topic',
          artistNamed,
        ),
        isEmpty,
      );
    });
  });
  group('a channel name with an affix (bug L3)', () {
    String? artistNamed(String name) => const {
      'clutch': 'Clutch',
      'pomplamoose': 'Pomplamoose',
      'music for pleasure': 'Music For Pleasure',
      'bigmusic': 'BigMusic',
    }[normalizeForSearch(name)];
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test(
      '"Music" goes when the title names the artist, with its ft. guest',
      () {
        const title =
            'Les Yeux Noirs (Dark Eyes) | Django Reinhardt | '
            'Pomplamoose ft. The Vignes Rooftop Revival';
        const read = (
          artist: 'Pomplamoose feat. The Vignes Rooftop Revival',
          title: 'Les Yeux Noirs (Dark Eyes)',
        );
        expect(p(title, 'PomplamooseMusic'), read);
        // Without music.db too: the title names Pomplamoose.
        expect(parseYouTubeTrack(title, 'PomplamooseMusic'), read);
        expect(parseYouTubeTrack(title, 'Pomplamoose Music'), read);
      },
    );

    test('"Official" goes in any case, "VEVO" as before', () {
      const read = (artist: 'Clutch', title: 'Profits of Doom');
      expect(p('Profits of Doom', 'OfficialClutch'), read);
      expect(parseYouTubeTrack('Profits of Doom', 'OfficialClutch'), read);
      expect(parseYouTubeTrack('Profits of Doom', 'Official Clutch'), read);
      expect(parseYouTubeTrack('Profits of Doom', 'ClutchOfficial'), read);
      expect(p('Profits of Doom', 'ClutchVEVO'), read);
      expect(p('Profits of Doom', 'ClutchMusic'), read);
    });

    test(
      'a name music.db knows, or one nothing confirms, keeps its "Music"',
      () {
        // A real artist's own name.
        expect(p('Some Song', 'BigMusic').artist, 'BigMusic');
        expect(
          p('Some Song', 'Music For Pleasure').artist,
          'Music For Pleasure',
        );
        // Neither music.db nor the title names "Pomplamoose".
        expect(
          parseYouTubeTrack('Les Yeux Noirs', 'PomplamooseMusic').artist,
          'PomplamooseMusic',
        );
        // Not glued after a small letter: no CamelCase suffix.
        expect(parseYouTubeTrack('Song', 'BIGMUSIC').artist, 'BIGMUSIC');
        // "Officially…" isn't the "Official" prefix.
        expect(
          parseYouTubeTrack('Song', 'Officially Yours').artist,
          'Officially Yours',
        );
        // A three-letter name in the title doesn't count.
        expect(parseYouTubeTrack('The Song', 'TheMusic').artist, 'TheMusic');
      },
    );

    test('"- Topic" channels are unaffected', () {
      expect(
        p('Profits of Doom', 'Clutch Music - Topic').artist,
        'Clutch Music',
      );
      expect(p('Profits of Doom', 'Official - Topic').artist, 'Official');
    });

    test('a title naming its artist keeps it', () {
      expect(p('Clutch - Profits of Doom', 'OfficialClutch'), (
        artist: 'Clutch',
        title: 'Profits of Doom',
      ));
    });
  });

  group('the playlist "Jesienna progresja (2018.10)" (2026-12-03)', () {
    String? artistNamed(String name) => const {
      'led zeppelin': 'Led Zeppelin',
      'archive': 'Archive',
      'the beatles': 'The Beatles',
      'dream theater': 'Dream Theater',
    }[normalizeForSearch(name)];
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('"Title - Artist": the right part an artist music.db knows', () {
      expect(
        p(
          "Since I've Been Lovin' You - Led Zeppelin HQ (with lyrics)",
          'Black Dog',
        ),
        (artist: 'Led Zeppelin', title: "Since I've Been Lovin' You"),
      );
      // The album's name in the bracket, the quality between asterisks.
      expect(p('Bullets - Archive (Controlling Crowds) *CD Quality*', 'x'), (
        artist: 'Archive',
        title: 'Bullets',
      ));
      // Not when the left part is a known artist too, nor without music.db.
      expect(p('Archive - Led Zeppelin', 'x'), (
        artist: 'Archive',
        title: 'Led Zeppelin',
      ));
      expect(
        parseYouTubeTrack(
          'Bullets - Archive (Controlling Crowds) *CD Quality*',
          'x',
        ),
        (artist: 'Bullets', title: 'Archive (Controlling Crowds)'),
      );
    });

    test('a doubled artist leaves no dash', () {
      const read = (
        artist: 'The Beatles',
        title: 'While My Guitar Gently Weeps [Love Version]',
      );
      const title =
          'The Beatles - The Beatles - While My Guitar Gently Weeps '
          '(Official Music Video) [Love Version]';
      expect(p(title, 'TheBeatlesVEVO'), read);
      expect(parseYouTubeTrack(title, 'TheBeatlesVEVO'), read);
    });

    test('"+ Lyrics" is upload junk; "A / B" is also tried as "A (B)"', () {
      expect(p('Dream Theater - Losing Time / Grande Finale + Lyrics', 'x'), (
        artist: 'Dream Theater',
        title: 'Losing Time / Grande Finale',
      ));
      expect(
        requestTitleOfVideo('Losing Time / Grande Finale + Lyrics'),
        'Losing Time / Grande Finale',
      );
      expect(
        titlesToMatch('Losing Time / Grande Finale + Lyrics'),
        contains('Losing Time (Grande Finale)'),
      );
      expect(titlesToMatch('A / B / C'), isNot(contains('A (B / C)')));
      expect(
        titleCoreKey('Losing Time (Grande Finale)'),
        titleCoreKey('Losing Time (Grand Finale)'),
      );
    });

    test('a dropped "g" counts as written out, a closing quote does not', () {
      expect(
        titleCoreKey("Since I've Been Lovin' You"),
        titleCoreKey("Since I've Been Loving You"),
      );
      expect(withDroppedG('Goin’ Home'), 'Going Home');
      expect(withDroppedG("'Berlin'"), "'Berlin'");
      expect(withDroppedG("Rock 'n' Roll"), "Rock 'n' Roll");
    });
  });

  group('the playlist "America (2018-12)" (2026-12-09)', () {
    String? artistNamed(String name) => const {
      'madonna': 'Madonna',
      'nina simone': 'Nina Simone',
      'billie holiday': 'Billie Holiday',
      'sonny and cher': 'Sonny & Cher',
      'cher': 'Cher',
      'the kinks': 'The Kinks',
    }[normalizeWithAnd(name)];
    String? onlyCher(String name) =>
        normalizeForSearch(name) == 'cher' ? 'Cher' : null;
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);
    const perfume = '𝒫𝑒𝓇𝒻𝓊𝓂𝑒 𝑀𝒶𝒹𝑜𝓃𝓃𝒶';

    test('"<known artist> | <title>": the pipe is no channel suffix', () {
      expect(
        p(
          'Madonna | American Life "Director\'s Cut UNCENSORED Version"',
          perfume,
        ),
        (artist: 'Madonna', title: 'American Life'),
      );
      expect(p('Madonna | American Life (Director\'s Cut)', perfume), (
        artist: 'Madonna',
        title: 'American Life',
      ));
      expect(p('Madonna | Frozen (Official Video)', 'x'), (
        artist: 'Madonna',
        title: 'Frozen',
      ));
      // A version's note stays, as a bracket.
      expect(p('Madonna | Frozen "Live in Paris"', 'x'), (
        artist: 'Madonna',
        title: 'Frozen (Live in Paris)',
      ));
      // An unknown left part, or no music.db, reads as before.
      expect(p('Perfume | American Life "Director\'s Cut"', 'x'), (
        artist: 'x',
        title: 'Perfume',
      ));
      expect(
        parseYouTubeTrack(
          'Madonna | American Life "Director\'s Cut UNCENSORED Version"',
          perfume,
        ),
        // The channel's styled letters as plain ones (playlist "Ну пиздець!", 2026-12-18).
        (artist: 'Perfume Madonna', title: 'Madonna'),
      );
      // The channel or junk alone after the pipe is still a suffix.
      expect(p('Madonna | Official Video', 'x'), (
        artist: 'x',
        title: 'Madonna',
      ));
      expect(p('Frozen | Madonna', 'Madonna'), (
        artist: 'Madonna',
        title: 'Frozen',
      ));
    });

    test('the other pipe rules are kept', () {
      // A branding suffix after "Song - Artist".
      expect(p('Madonna - Frozen | Warner Records', 'x'), (
        artist: 'Madonna',
        title: 'Frozen',
      ));
      expect(
        p('FRYDERYKI 2018 | Madonna | Frozen | Gala Fryderyk', 'Gala Fryderyk'),
        (artist: 'Madonna', title: 'Frozen'),
      );
      expect(p('Madonna | Cher | Nina Simone - mix', 'x'), (
        artist: 'Madonna, Cher, Nina Simone',
        title: 'mix',
      ));
    });

    test('"Artist-Title", the dash glued on both sides', () {
      expect(p('Nina Simone-I Loves You Porgy + Lyrics', 'wigwambam'), (
        artist: 'Nina Simone',
        title: 'I Loves You Porgy',
      ));
      // An artist music.db doesn't know: two names of capitalised words.
      const supremes = (
        artist: 'The Supremes',
        title: "You Keep Me Hangin' On",
      );
      expect(
        p("The Supremes-You Keep Me Hangin' On", 'iluvflorenceballard'),
        supremes,
      );
      expect(
        parseYouTubeTrack(
          "The Supremes-You Keep Me Hangin' On",
          'iluvflorenceballard',
        ),
        supremes,
      );
      // A known artist with one word, and past a hyphenated name.
      expect(p('Madonna-Frozen', 'x'), (artist: 'Madonna', title: 'Frozen'));
    });

    test('hyphenated words are not "Artist-Title"', () {
      ({String artist, String title}) channels(String title) =>
          (artist: 'x', title: title);
      for (final title in [
        'Jay-Z Big Pimpin',
        'T-Rex Get It On',
        'Hip-Hop Hooray',
        'Naughty By Nature Hip-Hop Hooray',
        'Cher Half-Breed',
        'Danny Elfman Spider-Man Main Title',
        'Madonna-Frozen',
        'the supremes-you keep me hangin on',
        'The Who-My Generation',
        'Sum 41-In Too Deep',
        'A Very Long Band Name Here-My Song',
        'Rock-A-Bye Your Baby-With A Dixie Melody',
      ]) {
        expect(parseYouTubeTrack(title, 'x'), channels(title), reason: title);
      }
      // Not when the channel is named in the title, or is a known artist.
      expect(
        parseYouTubeTrack('The Supremes-You Keep Me Hangin On', 'The Supremes'),
        (artist: 'The Supremes', title: 'The Supremes-You Keep Me Hangin On'),
      );
      expect(p('Bang Bang-My Baby Shot Me Down', 'Cher'), (
        artist: 'Cher',
        title: 'Bang Bang-My Baby Shot Me Down',
      ));
    });

    test('"<title> Lyrics <artist>"', () {
      expect(p('Strange Fruit Lyrics   Billie Holiday', 'Bat Orkhon'), (
        artist: 'Billie Holiday',
        title: 'Strange Fruit',
      ));
      expect(p('Billie Holiday Lyrics Strange Fruit', 'x'), (
        artist: 'Billie Holiday',
        title: 'Strange Fruit',
      ));
      // Neither side a known artist, or no music.db.
      expect(p('Strange Fruit Lyrics Explained', 'x'), (
        artist: 'x',
        title: 'Strange Fruit Lyrics Explained',
      ));
      expect(
        parseYouTubeTrack(
          'Strange Fruit Lyrics   Billie Holiday',
          'Bat Orkhon',
        ),
        (artist: 'Bat Orkhon', title: 'Strange Fruit Lyrics Billie Holiday'),
      );
    });

    test(
      '"Top of the Pops <year>" is junk; a joined credit after the title',
      () {
        const title = 'I Got You Babe - Sonny and Cher Top of the Pops 1965';
        expect(p(title, 'James Spisak'), (
          artist: 'Sonny & Cher',
          title: 'I Got You Babe',
        ));
        // music.db knowing only Cher: one name of one word doesn't make it a credit ("Kiss and
        // Make Up", 2026-12-26).
        expect(
          parseYouTubeTrack(title, 'James Spisak', artistNamed: onlyCher),
          (artist: 'I Got You Babe', title: 'Sonny and Cher'),
        );
        // Without music.db the junk still goes.
        expect(parseYouTubeTrack(title, 'James Spisak'), (
          artist: 'I Got You Babe',
          title: 'Sonny and Cher',
        ));
        expect(p('Cher - Believe - TOTP', 'x'), (
          artist: 'Cher',
          title: 'Believe',
        ));
        // The Kinks' song keeps its name.
        expect(p('The Kinks - Top of the Pops', 'x'), (
          artist: 'The Kinks',
          title: 'Top of the Pops',
        ));
        expect(
          titlesToMatch('I Got You Babe Top of the Pops 1965'),
          contains('I Got You Babe'),
        );
        // A credit none of whose names music.db knows isn't swapped.
        expect(
          parseYouTubeTrack('Song - Tom and Jerry', 'x', artistNamed: onlyCher),
          (artist: 'Song', title: 'Tom and Jerry'),
        );
      },
    );
  });

  group('the playlist "Playlista dla Olejnika (2019-06)" (2026-12-09)', () {
    // music.db's 天野月 goes by the synonym "Amano Tsukiko"; "Chou" is the Latin title of her
    // "蝶" — not an artist.
    String? artistNamed(String name) => const {
      'amano tsukiko': '天野月',
      '天野月': '天野月',
      'golden sun ost': 'Golden Sun OST',
    }[normalizeForSearch(name)];
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('lyrics words and languages run on at the end go', () {
      const title =
          "When You're Gone - Akira Yamaoka & Mary Elizabeth McGlynn Lyrics "
          'Español English';
      expect(
        parseYouTubeTrack(title, 'juno pp34').title,
        'Akira Yamaoka & Mary Elizabeth McGlynn',
      );
      // A language alone may be a name's.
      expect(parseYouTubeTrack('Kino - Speak English', 'x'), (
        artist: 'Kino',
        title: 'Speak English',
      ));
    });

    test('a leading bracket naming the game, a subtitles part, the artist '
        'music.db knows on the right', () {
      const title =
          '[ Fatal Frame 2 ] Chou - Amano Tsukiko - English Sub & Singable '
          'Lyrics';
      // music.db's name of the artist the synonym stands for, as for any swap.
      expect(p(title, 'Akane Z'), (artist: '天野月', title: 'Chou'));
      // The artist on the left: no swap, the name as written.
      expect(p('[ Fatal Frame 2 ] Amano Tsukiko - Chou - Eng Subs', 'x'), (
        artist: 'Amano Tsukiko',
        title: 'Chou',
      ));
      // Without music.db nothing tells the sides apart, but the junk still goes.
      expect(parseYouTubeTrack(title, 'Akane Z'), (
        artist: 'Chou',
        title: 'Amano Tsukiko',
      ));
    });

    test('subtitle words are junk only as a whole part', () {
      // A real title with "Lyrics" in it stays.
      expect(p('Some Band - Lyrics of Love', 'x'), (
        artist: 'Some Band',
        title: 'Lyrics of Love',
      ));
      expect(p('Some Band - Lyrics of Love - Romaji Translation', 'x'), (
        artist: 'Some Band',
        title: 'Lyrics of Love',
      ));
      expect(p('Some Band - My Song - English and Love', 'x'), (
        artist: 'Some Band',
        title: 'My Song - English and Love',
      ));
      // Two parts: the title by the channel, as for "- Lyric Video".
      expect(p('Chou - English Subbed', 'Akane Z'), (
        artist: 'Akane Z',
        title: 'Chou',
      ));
    });

    test('a leading bracket stays when nothing else splits, or it is an '
        'artist', () {
      expect(p('[Alexandros] - Kaiju', 'x'), (
        artist: '[Alexandros]',
        title: 'Kaiju',
      ));
      expect(
        parseYouTubeTrack(
          '[Alexandros] Kaiju - Live',
          'x',
          artistNamed: (name) =>
              normalizeForSearch(name) == 'alexandros' ? '[Alexandros]' : null,
        ).artist,
        '[Alexandros] Kaiju',
      );
    });

    test('"<work> Soundtrack: <track>" by an uploader', () {
      expect(p('Golden Sun Soundtrack: Isaac Battle Theme', 'Reece Parry'), (
        artist: 'Golden Sun Soundtrack',
        title: 'Isaac Battle Theme',
      ));
      expect(
        p(
          'Metal Gear Solid 3 Snake Eater Soundtrack: Snake Eater',
          'alvaroduck',
        ),
        (
          artist: 'Metal Gear Solid 3 Snake Eater Soundtrack',
          title: 'Snake Eater',
        ),
      );
      expect(
        p(
          'CIVILIZATION III Conquests music:  Japanese Theme 1',
          'WaywardSquire',
        ),
        (artist: 'CIVILIZATION III Conquests music', title: 'Japanese Theme 1'),
      );
      // Without music.db too.
      expect(
        parseYouTubeTrack(
          'Golden Sun Soundtrack: Isaac Battle Theme',
          'Reece Parry',
        ),
        (artist: 'Golden Sun Soundtrack', title: 'Isaac Battle Theme'),
      );
      expect(parseYouTubeTrack('Tekken 5 OST: Main Theme', 'x'), (
        artist: 'Tekken 5 OST',
        title: 'Main Theme',
      ));
    });

    test('"Artist: Title" with an unknown prefix that is no soundtrack '
        'reads as before', () {
      expect(p('Some Guy: My Song', 'Uploader'), (
        artist: 'Uploader',
        title: 'Some Guy: My Song',
      ));
      // A lone "Music" names no work.
      expect(p('Music: My Song', 'Uploader'), (
        artist: 'Uploader',
        title: 'Music: My Song',
      ));
      expect(p('Uploader: My Song', 'Uploader'), (
        artist: 'Uploader',
        title: 'My Song',
      ));
    });
  });
  group('the playlist "Lietuva 2019 vasara" (2026-12-10)', () {
    String? artistNamed(String name) => const {
      'kino': 'Kino',
      'zas': 'Zas',
      'sventinis bankuchenas known': 'Šventinis bankuchenas known',
    }[normalizeForSearch(name)];
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('an uploaded file\'s extension at the title\'s end goes', () {
      expect(p('Isjunk Sviesa - Geriam Degtine.mov', 'BETABU ir KO'), (
        artist: 'Isjunk Sviesa',
        title: 'Geriam Degtine',
      ));
      expect(parseYouTubeTrack('Isjunk Sviesa - Geriam Degtine.MP4', 'x'), (
        artist: 'Isjunk Sviesa',
        title: 'Geriam Degtine',
      ));
      for (final ext in [
        'mov', 'mp4', 'avi', 'wmv', 'mkv', 'flv', 'webm', '3gp', 'mpg', //
        'mpeg', 'm4v', 'mp3', 'wav', 'm4a', 'flac', 'ogg',
      ]) {
        expect(
          p('Some Band - My Song.$ext', 'x').title,
          'My Song',
          reason: ext,
        );
      }
      // Before a junk bracket too.
      expect(p('Some Band - My Song.avi (Official Video)', 'x'), (
        artist: 'Some Band',
        title: 'My Song',
      ));
      // A stored title asked for again loses it as well.
      expect(requestTitleOfVideo('Geriam Degtine.mov'), 'Geriam Degtine');
    });

    test('a dot-word that is no extension stays', () {
      expect(p('Some Band - Mr. Blue Sky', 'x').title, 'Mr. Blue Sky');
      expect(
        p('Some Band - Visit example.com', 'x').title,
        'Visit example.com',
      );
      expect(p('Some Band - My Song.movie', 'x').title, 'My Song.movie');
      // An extension in the middle isn't the file's.
      expect(p('Some Band - Mp3.mov Blues', 'x').title, 'Mp3.mov Blues');
    });

    test(
      'a stylised spelling of the channel\'s name takes the channel\'s name',
      () {
        expect(
          p(
            'Šventinão bankuchenão – Vãsaraš atostogaš',
            'Šventinis bankuchenas',
          ),
          (artist: 'Šventinis bankuchenas', title: 'Vãsaraš atostogaš'),
        );
        // The channel read without its affixes.
        expect(
          p(
            'Šventinão bankuchenão – Vãsaraš atostogaš',
            'Šventinis bankuchenas Official',
          ),
          (artist: 'Šventinis bankuchenas', title: 'Vãsaraš atostogaš'),
        );
        expect(
          p(
            'Šventinão bankuchenão – Vãsaraš atostogaš',
            'ŠventinisbankuchenasVEVO',
          ),
          (artist: 'Šventinisbankuchenas', title: 'Vãsaraš atostogaš'),
        );
        // Without music.db nothing says the title's artist is unknown: as written.
        expect(
          parseYouTubeTrack(
            'Šventinão bankuchenão – Vãsaraš atostogaš',
            'Šventinis bankuchenas',
          ),
          (artist: 'Šventinão bankuchenão', title: 'Vãsaraš atostogaš'),
        );
      },
    );

    test('the channel\'s name doesn\'t replace an unrelated, known, equal or '
        'short artist', () {
      // Unrelated channels.
      expect(p('Zas - Cepelinai', 'Dat Guy'), (
        artist: 'Zas',
        title: 'Cepelinai',
      ));
      expect(p('Zaz - Cepelinai', 'Dat Guy'), (
        artist: 'Zaz',
        title: 'Cepelinai',
      ));
      expect(
        p('Isjunk Sviesa - Geriam Degtine', 'BETABU ir KO').artist,
        'Isjunk Sviesa',
      );
      // An artist music.db knows.
      expect(
        p('Šventinis bankuchenas known - Daina', 'Šventinis bankuchenai known'),
        (artist: 'Šventinis bankuchenas known', title: 'Daina'),
      );
      // The same name on its VEVO / Official channel, spelt with diacritics or not.
      expect(
        p(
          'Šventinis Bankuchenas - Daina',
          'Sventinis bankuchenas Official',
        ).artist,
        'Šventinis Bankuchenas',
      );
      expect(
        p('Sventinis bankuchenas - Daina', 'SventinisbankuchenasVEVO').artist,
        'Sventinis bankuchenas',
      );
      // Too short to tell: "Kina" isn't "Kino"'s spelling.
      expect(p('Kina - Gruppa krovi', 'Kino'), (
        artist: 'Kina',
        title: 'Gruppa krovi',
      ));
      expect(p('Kinas - Daina', 'Kinos').artist, 'Kinas');
    });
  });

  group('the playlist "SSメテリク (2020-11)" (2026-12-17)', () {
    String? artistNamed(String name) => const {
      'walk off the earth': 'Walk off the Earth',
      'lady gaga': 'Lady Gaga',
      'jura stublic': 'Jura Stublić',
      'film': 'Film',
      'alex metric': 'Alex Metric',
    }[normalizeForSearch(name)];
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('"Artist「Title」" with the upload\'s junk after it', () {
      expect(p('嘘とカメレオン「されど奇術師は賽を振る」MV', '嘘とカメレオンofficial'), (
        artist: '嘘とカメレオン',
        title: 'されど奇術師は賽を振る',
      ));
      expect(p('ポルカドットスティングレイ「テレキャスター･ストライプ」MV', 'x'), (
        artist: 'ポルカドットスティングレイ',
        title: 'テレキャスター･ストライプ',
      ));
      expect(p('SHISHAMO「中庭の少女たち」', 'shishamoofficial'), (
        artist: 'SHISHAMO',
        title: '中庭の少女たち',
      ));
      expect(p('Saucy Dog「いつか」MUSIC VIDEO', 'Saucy Dog'), (
        artist: 'Saucy Dog',
        title: 'いつか',
      ));
      expect(p('シンリズム「彼女のカメラ」', 'シンリズム OFFICIAL CHANNEL'), (
        artist: 'シンリズム',
        title: '彼女のカメラ',
      ));
      // Anything else after the brackets leaves the title unread.
      expect(p('Saucy Dog「いつか」(Live at Budokan)', 'x').artist, 'x');
      // A channel's "OFFICIAL CHANNEL" is no part of the artist's name.
      expect(p('彼女のカメラ', 'シンリズム OFFICIAL CHANNEL').artist, 'シンリズム');
    });

    test('a title in single quotes after "ARTIST ft. GUEST"; a soundtrack', () {
      expect(
        p('DIE ANTWOORD ft. The Black Goat ‘ALIEN’ (Official Video)', 'x'),
        (artist: 'DIE ANTWOORD feat. The Black Goat', title: 'ALIEN'),
      );
      expect(p("Guns N' Roses 'Patience'", 'x').title, isNot('Patience'));
      expect(p('Phantom Brave "BAR" OST', 'RpgOverlordGamer'), (
        artist: 'Phantom Brave OST',
        title: 'BAR',
      ));
    });

    test('"Title - Performer (Original Cover) Ft. Guest" by the performer', () {
      expect(
        p(
          'The Edge of Glory - Walk off the Earth (Lady Gaga Cover) Ft. Roomie',
          'Walk off the Earth',
        ),
        (
          artist: 'Walk off the Earth feat. Roomie',
          title: 'The Edge of Glory (Lady Gaga cover)',
        ),
      );
      // A performer neither the channel nor known stays as read.
      expect(
        p('The Edge of Glory - Some Band (Lady Gaga Cover)', 'Fan').artist,
        'The Edge of Glory',
      );
    });

    test('a soundtrack before a glued "Artist- Title"; a joined credit', () {
      expect(
        p('FIFA 12 Soundtrack- Alex Metric and Steve- Open Your Eyes', 'x'),
        (artist: 'Alex Metric and Steve', title: 'Open Your Eyes'),
      );
      expect(p('Jura Stublić & Film-Srce na cesti', 'YUGOgent'), (
        artist: 'Jura Stublić & Film',
        title: 'Srce na cesti',
      ));
    });

    test('explicit and clean versions are cut for matching only', () {
      expect(
        titlesToMatch('Enter The Ninja (Explicit Version)'),
        contains('Enter The Ninja'),
      );
      expect(titlesToMatch('Alien (Clean Version)'), contains('Alien'));
      expect(titlesToMatch('Alien (Explicit)'), contains('Alien'));
      expect(
        titleCoreKey('Enter The Ninja (Explicit Version)'),
        'enter the ninja',
      );
    });
  });

  group('the playlist "Ну пиздець!" (2026-12-18)', () {
    String? artistNamed(String name) => const {
      'ogenj': 'Ogenj',
      'fa koprivnica': 'FA Koprivnica',
      'vavan noggano': 'Vavan Noggano',
      'the cranberries': 'The Cranberries',
      'thecranberries': 'The Cranberries',
    }[normalizeForSearch(name)];
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test(
      'a self-titled song with junk after it keeps its name as the title',
      () {
        expect(p('Defekt Muzgó - Defekt Muzgó (HQ)', 'Oskar -__-'), (
          artist: 'Defekt Muzgó',
          title: 'Defekt Muzgó',
        ));
        // A self-titled release still keeps its name.
        expect(
          p('Skinshape - Skinshape LP [Full Album]', 'x').title,
          'Skinshape LP [Full Album]',
        );
      },
    );

    test('the artist named again after the title, with a guest', () {
      expect(
        p(
          'MINMI - imacoco MINMI feat.T-SPICE official Music Video',
          'MINMI channel',
        ),
        (artist: 'MINMI feat. T-SPICE', title: 'imacoco'),
      );
      expect(p('MINMI - imacoco MINMI', 'x').title, 'imacoco MINMI');
    });

    test('halfwidth corner brackets', () {
      expect(p('MINMI｢T.T.T.｣', 'MINMI'), (artist: 'MINMI', title: 'T.T.T.'));
      expect(p('MINMI｢STEP｣', 'MINMI'), (artist: 'MINMI', title: 'STEP'));
    });

    test('quotes inside a joined credit of known artists, the title after the '
        'dash', () {
      expect(
        p(
          'Ogenj & FA “Koprivnica” - Kaj nebi bilo (Official Music Video)',
          'Ogenj',
        ),
        (artist: 'Ogenj & FA Koprivnica', title: 'Kaj nebi bilo'),
      );
      // Without known artists the quotes stay the song.
      expect(
        parseYouTubeTrack('Ogenj & FA “Koprivnica” - Kaj nebi bilo', 'Ogenj'),
        (artist: 'Ogenj & FA', title: 'Koprivnica'),
      );
    });

    test(
      'a version beside a remaster in one bracket stays, the remaster goes',
      () {
        expect(
          p(
            'Beautiful World (Planitb Acoustica Mix / 2014 Remastered)',
            'Utada - Topic',
          ),
          (artist: 'Utada', title: 'Beautiful World (Planitb Acoustica Mix)'),
        );
        expect(
          p('Song (Official Video / 2014 Remastered)', 'Band - Topic').title,
          'Song',
        );
        expect(
          titlesToMatch('Beautiful World -2021 Remastered-'),
          contains('Beautiful World'),
        );
        expect(
          titlesToMatch('Beautiful World - Remastered 2009'),
          contains('Beautiful World'),
        );
      },
    );

    test('styled letters read as plain ones; "(Unofficial)" is junk', () {
      expect(
        p(
          '𝐂𝐥𝐚𝐬𝐬𝐢𝐱 𝐍𝐨𝐮𝐯𝐞𝐚𝐮𝐱 - 𝐍𝐞𝐯𝐞𝐫 𝐍𝐞𝐯𝐞𝐫 𝐂𝐨𝐦𝐞𝐬 (𝐔𝐧𝐨𝐟𝐟𝐢𝐜𝐢𝐚𝐥)',
          'Віталій',
        ),
        (artist: 'Classix Nouveaux', title: 'Never Never Comes'),
      );
    });

    test('a hashtag that is the whole title after the dash', () {
      expect(p('Vavan Noggano - #НЕКОРОНА', 'VAVAN'), (
        artist: 'Vavan Noggano',
        title: '#НЕКОРОНА',
      ));
      // Hashtags beside a title still go.
      expect(p('Kayah - Testosteron #hot16', 'x').title, 'Testosteron');
    });

    test('a channel named "<Artist>TV" is a known artist', () {
      expect(p('Dreams', 'TheCranberriesTV').artist, 'The Cranberries');
      expect(p('Song', 'UnknownBandTV').artist, 'UnknownBandTV');
      expect(withoutTvSuffix('MTV'), isNull);
    });
  });

  group('the playlist of 2026-12-18 (Leina Player\'s missing songs)', () {
    String? artistNamed(String name) => const {
      'pink floyd': 'Pink Floyd',
      'clean bandit': 'Clean Bandit',
      'the hustle standard': 'The Hustle Standard',
      'motorhead': 'Motörhead',
      'death': 'Death',
    }[normalizeForSearch(name)];
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('" _ " splits artist and title; a capital "MV" / "PV" is junk', () {
      expect(p('John Park(존박) _ Falling MV', '1theK (원더케이)'), (
        artist: 'John Park(존박)',
        title: 'Falling',
      ));
      expect(p('ＰＳＹ・Ｓ - PARACHUTE LIMIT／パラシュート・リミット [PV]', 'Agent DoubleOOP'), (
        artist: 'ＰＳＹ・Ｓ',
        title: 'PARACHUTE LIMIT／パラシュート・リミット',
      ));
      // Only in capitals.
      expect(p('Band - Song Mv', 'x').title, 'Song Mv');
    });

    test(
      'junk between slashes is a junk bracket; titles between them stay',
      () {
        expect(
          p('Ivan NAVI - Такі Молоді /Official Music Video/', 'Ivan NAVI'),
          (artist: 'Ivan NAVI', title: 'Такі Молоді'),
        );
        expect(
          titlesToMatch('Такі Молоді /Official Music Video/'),
          contains('Такі Молоді'),
        );
        expect(p('Band - Love / Hate', 'x').title, 'Love / Hate');
      },
    );

    test('"(Studio Version)" is junk; a swapped "Title - Artist HD"', () {
      expect(p('Money - Pink Floyd HD (Studio Version)', 'Arturo'), (
        artist: 'Pink Floyd',
        title: 'Money',
      ));
      expect(titlesToMatch('Money (Studio Version)'), contains('Money'));
    });

    test('"Title by Artist & Channel" on the channel', () {
      expect(
        p(
          'WHAT I LIVE FOR by Rob Bailey & The Hustle Standard',
          'The Hustle Standard',
        ),
        (artist: 'Rob Bailey & The Hustle Standard', title: 'WHAT I LIVE FOR'),
      );
      // "by" naming anyone but the channel stays part of the title.
      expect(p('Killed by Death', 'Motörhead').title, 'Killed by Death');
    });

    test('a pipe part "Artist - Title" with a known artist', () {
      expect(
        p(
          'If Minecraft was a Rhythm Game | Clean Bandit - Higher feat. iann dior',
          'DoodleChaos',
        ),
        (artist: 'Clean Bandit', title: 'Higher feat. iann dior'),
      );
      expect(
        p('If Minecraft was a Rhythm Game | Nobody - Higher', 'DoodleChaos'),
        (artist: 'DoodleChaos', title: 'If Minecraft was a Rhythm Game'),
      );
    });

    test('an uploader\'s "[… BLEND]" is cut for matching only', () {
      expect(
        titlesToMatch('ZBUDUJE CI DOM [LNT BLEND]'),
        contains('ZBUDUJE CI DOM'),
      );
      expect(
        p('Quebonafide x Bitamina - ZBUDUJE CI DOM [LNT BLEND]', 'LNT').title,
        'ZBUDUJE CI DOM [LNT BLEND]',
      );
    });
  });

  group('the playlist "Pidvallia" (2026-12-20)', () {
    const known = {
      'Daft Punk',
      'Pomplamoose',
      'Django Reinhardt',
      'Pixies',
      'Radiohead',
      'AURORA',
      'Martin Miller',
      'Sabaton',
      'Held',
    };
    String? artistNamed(String name) {
      for (final artist in known) {
        if (normalizeForSearch(artist) == normalizeForSearch(name)) {
          return artist;
        }
      }
      return null;
    }

    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('"Original | Title | Performer" by the performer\'s channel', () {
      expect(
        p('Daft Punk | Something About Us | Pomplamoose', 'PomplamooseMusic'),
        (artist: 'Pomplamoose', title: 'Something About Us (Daft Punk cover)'),
      );
      // The title first: the parts after the pipe go, as before.
      expect(
        p(
          'Les Yeux Noirs (Dark Eyes) | Django Reinhardt | Pomplamoose',
          'PomplamooseMusic',
        ),
        (artist: 'Pomplamoose', title: 'Les Yeux Noirs (Dark Eyes)'),
      );
      // The last part isn't the channel's artist.
      expect(
        p('Daft Punk | Something About Us | Someone', 'PomplamooseMusic').title,
        isNot(contains('Something About Us')),
      );
    });

    test('subtitles junk goes whole, never cut inside a bracket', () {
      expect(
        p(
          'Sabaton - The Hammer Has Fallen PL (polskie napisy)',
          'GhostDog780430',
        ),
        (artist: 'Sabaton', title: 'The Hammer Has Fallen'),
      );
      expect(
        p('Sabaton - The Hammer Has Fallen (napisy PL)', 'x').title,
        'The Hammer Has Fallen',
      );
      expect(
        p('Sabaton - The Hammer Has Fallen polskie napisy', 'x').title,
        'The Hammer Has Fallen',
      );
      expect(
        p('Sabaton - The Hammer Has Fallen with lyrics/subs', 'x').title,
        'The Hammer Has Fallen',
      );
      // A language alone isn't junk, nor a bracket without a subtitles word.
      expect(
        p('Sabaton - The Hammer Has Fallen (English)', 'x').title,
        'The Hammer Has Fallen (English)',
      );
      expect(
        titlesToMatch('The Hammer Has Fallen PL (polskie napisy)'),
        contains('The Hammer Has Fallen'),
      );
    });

    test('"Title - Original (cover) by Performer"', () {
      expect(
        p('where is my mind? - pixies (cover) by alicia widar', 'Alicia Widar'),
        (artist: 'Alicia Widar', title: 'where is my mind? (Pixies cover)'),
      );
      // "Artist - Title (cover) by X" as before.
      expect(p('Radiohead - Creep (cover) by alicia widar', 'Alicia Widar'), (
        artist: 'Alicia Widar',
        title: 'Creep (cover)',
      ));
    });

    test('a show before a colon, then a known artist and a quoted title', () {
      expect(
        p(
          'P3 Christine Live: AURORA "Believer" (Imagine Dragons cover)',
          'NRK P3',
        ),
        (artist: 'AURORA', title: 'Believer (Imagine Dragons cover)'),
      );
      expect(
        p('P3 Christine Live: Nobody Known "Believer"', 'NRK P3').artist,
        isNot('Nobody Known'),
      );
    });

    test('"Title (Cover) - Performer - Live in Studio": the version is the '
        'song\'s', () {
      expect(
        p(
          'Get Lucky (Daft Punk & Pharrell Williams Cover) - Martin Miller & '
              'Kirk Fletcher - Live in Studio',
          'Martin Miller',
        ),
        (
          artist: 'Martin Miller & Kirk Fletcher',
          title:
              'Get Lucky (Daft Punk & Pharrell Williams Cover) '
              '(Live in Studio)',
        ),
      );
    });

    test('a description between emoji at the end isn\'t the artist\'s', () {
      expect(
        p(
          '"NUR weißt DU nichts DAVON" - Held 🎵 Gothic Hip Hop 🎶',
          'Jorgenson',
        ),
        (artist: 'Held', title: 'NUR weißt DU nichts DAVON'),
      );
      expect(p('Kult - Arahja 🔥 Remix 🔥', 'Fan'), (
        artist: 'Kult',
        title: 'Arahja Remix',
      ));
      expect(normalizeForSearch('weißt'), normalizeForSearch('weisst'));
      expect(normalizeForSearch('WEIẞT'), 'weisst');
    });

    test('a version after a pipe stays the title\'s', () {
      expect(p('Rick & Morty - Evil Morty | Sad Piano Version', 'Lucas King'), (
        artist: 'Rick & Morty',
        title: 'Evil Morty (Sad Piano Version)',
      ));
      expect(
        p('Rick & Morty - Evil Morty | Official Video', 'Lucas King').title,
        'Evil Morty',
      );
      expect(
        p('Rick & Morty - Evil Morty | Radio Edit', 'Lucas King').title,
        'Evil Morty',
      );
    });
  });

  group('the history playlists of 2026-12-23', () {
    String? artistNamed(String name) => const {
      'kamil bednarek': 'Kamil Bednarek',
      'safri duo': 'Safri Duo',
      'levi doron': 'Levi Doron',
      'cyberpunk edgerunners': 'Cyberpunk: Edgerunners [OST]',
      'ryszard rynkowski': 'Ryszard Rynkowski',
      'enej': 'Enej',
      'czerwone gitary': 'Czerwone Gitary',
      'halina frackowiak': 'Halina Frąckowiak',
    }[normalizeForSearch(name)];
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('an uploader\'s note at the end isn\'t the title\'s', () {
      expect(
        p('Myslovitz - Sprzedawcy Marzeń +  tekst', 'x').title,
        'Sprzedawcy Marzeń',
      );
      expect(
        p('Kasia Kowalska - Bezpowrotnie ✨ 432 Hz', 'x').title,
        'Bezpowrotnie',
      );
      expect(
        p('Someone - Old Song ORIGINAL VERSION (1959)', 'x').title,
        'Old Song',
      );
      expect(
        p('Someone - Stara - 1961 - H264 - Bibloteka - BICEPS', 'x').title,
        'Stara',
      );
      // A title's own number, or "Original" alone, stays.
      expect(p('Someone - Room 432', 'x').title, 'Room 432');
      expect(p('Someone - The Original', 'x').title, 'The Original');
    });

    test('dashes lost to runs of spaces', () {
      expect(p('▶ Czerwone Gitary   Anna Maria   YouTube', 'x'), (
        artist: 'Czerwone Gitary',
        title: 'Anna Maria',
      ));
      expect(p('Kult - Arahja   na żywo', 'x').artist, 'Kult');
    });

    test('a dash with a space only before it', () {
      expect(p('HALINA FRACKOWIAK -Papierowy ksiezyc', 'gumis186k'), (
        artist: 'HALINA FRACKOWIAK',
        title: 'Papierowy ksiezyc',
      ));
      expect(p('Arahja -live', 'Kult').artist, 'Kult');
    });

    test(
      'the channel completes a surname music.db knows with a first name',
      () {
        expect(
          p('Bednarek - Cisza (Official Video)', 'Kamil Bednarek Official'),
          (artist: 'Kamil Bednarek', title: 'Cisza'),
        );
        expect(p('Bednarek - Cisza', 'Fan').artist, 'Bednarek');
        expect(p('Kowalski - Cisza', 'Jan Kowalski').artist, 'Kowalski');
      },
    );

    test('the channel\'s name before a song set between symbols', () {
      expect(p('Yung Lean ♦ Ginseng Strip 2002 ♦', 'Yung Lean'), (
        artist: 'Yung Lean',
        title: 'Ginseng Strip 2002',
      ));
    });

    test('a game or anime named first', () {
      expect(
        p(
          'FIFA Football 2003 - Safri Duo - Played-A-Live [PC Soundtrack]',
          'x',
        ),
        (artist: 'Safri Duo', title: 'Played-A-Live'),
      );
      const cover =
          'Cyberpunk: Edgerunners - I Really Want To Stay At Your House - '
          '80s Cover (feat. @Minachua )';
      expect(p(cover, 'Levi Doron'), (
        artist: 'Levi Doron',
        title: 'I Really Want To Stay At Your House',
      ));
      expect(p(cover, 'Fan').artist, isNot('Fan'));
    });

    test('"Title - Surname First name", and a Polish official channel', () {
      expect(p('Ach te baby  - Rynkowski Ryszard', 'babcia0987'), (
        artist: 'Ryszard Rynkowski',
        title: 'Ach te baby',
      ));
      expect(p('Skrzydlate Ręce (Oficjalny Teledysk)', 'EnejOficjalny'), (
        artist: 'Enej',
        title: 'Skrzydlate Ręce',
      ));
    });
  });

  group('the old playlists of 2026-12-23', () {
    const known = {
      'Frankie Goes to Hollywood',
      'Berlin',
      'Clean Bandit',
      'Daft Punk',
      'Lavon Volski',
      'Маргарыта Ляўчук',
      'Андрэй Павук',
      'Panic! At The Disco',
      'Wham!',
      'George Michael',
      'Mariachi Vargas Oficial',
    };
    String? artistNamed(String name) {
      for (final artist in known) {
        if (normalizeForSearch(artist) == normalizeForSearch(name)) {
          return artist;
        }
      }
      return null;
    }

    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('a game\'s radio station before the pipe, the song after it', () {
      expect(
        p(
          'GTA: Vice City Stories - Wave 103 | Frankie Goes to Hollywood - '
              '"Relax" (Poor quality)',
          'GTA Soundtracks',
        ),
        (artist: 'Frankie Goes to Hollywood', title: 'Relax (Poor quality)'),
      );
      // The first part's artist is known, on either side of the dash, or is the channel.
      expect(p('Daft Punk - One More Time | Clean Bandit - Higher', 'x'), (
        artist: 'Daft Punk',
        title: 'One More Time',
      ));
      expect(p('One More Time - Daft Punk | Clean Bandit - Higher', 'x'), (
        artist: 'Daft Punk',
        title: 'One More Time',
      ));
      expect(p('Nobody - Song | Clean Bandit - Higher', 'Nobody Official'), (
        artist: 'Nobody',
        title: 'Song',
      ));
      expect(p('Nobody & Daft Punk - Song | Clean Bandit - Higher', 'x'), (
        artist: 'Nobody & Daft Punk',
        title: 'Song',
      ));
      // Nobody known after the pipe either.
      expect(p('Some Game - Radio | Nobody - Higher', 'x'), (
        artist: 'Some Game',
        title: 'Radio',
      ));
    });

    test('"WIDEO" / "NOWOŚĆ" at the end, "(orginal version)"', () {
      expect(
        p('Dawid Zły - Wszëtce Lëdze WIDEO | KaszubskiHipHop.pl', 'Dawid Zły'),
        (artist: 'Dawid Zły', title: 'Wszëtce Lëdze'),
      );
      for (final word in ['NOWOŚĆ', 'nowość', 'wideo']) {
        expect(p('RED LIPS - Czarne i białe ( official video ) $word', 'x'), (
          artist: 'RED LIPS',
          title: 'Czarne i białe',
        ));
      }
      expect(
        titlesToMatch('Ta dziewczyna (orginal version)'),
        contains('Ta dziewczyna'),
      );
      expect(p('Band - Moje wideo', 'x').title, 'Moje wideo');
      expect(p('Band - Piosenka (Live) wideo', 'x').title, contains('wideo'));
      expect(p('Band - WIDEO', 'x').title, 'WIDEO');
    });

    test('" // " is a pipe', () {
      expect(p('STRFKR // Isabella of Castile', 'STRFKR Music'), (
        artist: 'STRFKR',
        title: 'Isabella of Castile',
      ));
      expect(p('Daft Punk // One More Time', 'x'), (
        artist: 'Daft Punk',
        title: 'One More Time',
      ));
      expect(
        p(
          'WE BUTTER THE BREAD WITH BUTTER - N!CE (2021) // Official Music '
              'Video // AFM Records',
          'AFM Records',
        ),
        (artist: 'WE BUTTER THE BREAD WITH BUTTER', title: 'N!CE'),
      );
      expect(p('Ola Bilińska – A jingele, a mejdele // Berjozkele', 'x'), (
        artist: 'Ola Bilińska',
        title: 'A jingele, a mejdele',
      ));
      // Not where the cut would lose the artist or the title.
      expect(p('Dead Air // Halloween 1998 - Daft Punk', 'x'), (
        artist: 'Daft Punk',
        title: 'Dead Air // Halloween 1998',
      ));
      expect(p('Daft Punk | Dead Air // Halloween 1998', 'x'), (
        artist: 'Daft Punk',
        title: 'Dead Air // Halloween 1998',
      ));
      // Only with spaces around it.
      expect(p('Band - One//Two', 'x').title, 'One//Two');
    });

    test('a channel\'s "(Oficial)"', () {
      for (final channel in [
        'Céu (Oficial)',
        'Céu [Official]',
        'Céu Oficial',
      ]) {
        expect(p('Malemolencia', channel), (
          artist: 'Céu',
          title: 'Malemolencia',
        ));
      }
      // The artist's name in music.db, and a word that only ends so.
      expect(
        p('Jarabe tapatío', 'Mariachi Vargas Oficial').artist,
        'Mariachi Vargas Oficial',
      );
      expect(p('Song', 'Extraoficial').artist, 'Extraoficial');
    });

    test('a slogan before the artist', () {
      expect(
        p(
          'Упершыню па-беларуску! Маргарыта Ляўчук feat. Nizkiz - Царыца Ночы '
              '(В.А.Моцарт)',
          'TuzinFM',
        ),
        (
          artist: 'Маргарыта Ляўчук feat. Nizkiz',
          title: 'Царыца Ночы (В.А.Моцарт)',
        ),
      );
      expect(
        p('Panic! At The Disco - Song', 'x').artist,
        'Panic! At The Disco',
      );
      expect(withoutSlogan('Wham! George Michael', artistNamed), isNull);
      expect(withoutSlogan('Wham! & George Michael', artistNamed), isNull);
      expect(withoutSlogan('Nowość! Nobody', artistNamed), isNull);
    });

    test('" . " splits only beside a known artist', () {
      const channel = 'Margarita Levchuk . Soprano';
      expect(p('PAŁON . Lavon Volski feat. Margarita Levchuk', channel), (
        artist: 'Lavon Volski feat. Margarita Levchuk',
        title: 'PAŁON',
      ));
      expect(p('ЗОРКА ВЕНЕРА . Маргарыта Ляўчук і Андрэй Павук', channel), (
        artist: 'Маргарыта Ляўчук і Андрэй Павук',
        title: 'ЗОРКА ВЕНЕРА',
      ));
      expect(p('One . Two', 'x').title, 'One . Two');
      expect(p('Daft Punk . One . Two', 'x').title, contains('One . Two'));
    });
  });

  group('the old playlists of 2026-12-24', () {
    const known = {'Robert Plant', 'Johnny Cash', 'Hurt', 'Leo Sayer'};
    String? artistNamed(String name) => known
        .where((a) => normalizeForSearch(a) == normalizeForSearch(name))
        .firstOrNull;
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('artist and title between pipes, only junk after them', () {
      const title = "Robert Plant | 'Darkness Darkness' | Official Music Video";
      expect(p(title, 'Robert Plant'), (
        artist: 'Robert Plant',
        title: 'Darkness Darkness',
      ));
      // The title first, though a band has that name: the channel is the artist.
      expect(p('Hurt | Johnny Cash | Official Video', 'Johnny Cash'), (
        artist: 'Johnny Cash',
        title: 'Hurt',
      ));
    });

    test('a self-titled song never has only its bracket as the title', () {
      expect(
        p(
          'Last Rhythm - Last Rhythm (Original Club Mix)',
          'LastRhythmOfficial',
        ),
        (artist: 'Last Rhythm', title: 'Last Rhythm (Original Club Mix)'),
      );
    });

    test('a channel naming itself after a bullet', () {
      expect(p('Leo Sayer - When I Need You • TopPop', 'TopPop'), (
        artist: 'Leo Sayer',
        title: 'When I Need You',
      ));
      // Nobody music.db knows before the dash: the last part stays the artist.
      expect(p('One - Two • Somebody', 'Somebody').artist, 'Somebody');
    });

    test('a long vowel mark standing alone is a dash', () {
      expect(p('MASS OF THE FERMENTING DREGS ー Sugar', 'StargazerHoshi'), (
        artist: 'MASS OF THE FERMENTING DREGS',
        title: 'Sugar',
      ));
      expect(p('シンリズム - スーパー', 'x').title, 'スーパー');
    });

    test('an album and a track number before the title, for matching', () {
      expect(titlesToMatch('Heavi Metal #06 - Furiat'), contains('Furiat'));
      for (final title in ['Symphony #5 - Allegro', 'Funk #49 - Live']) {
        expect(titlesToMatch(title), [title]);
      }
    });
  });

  group('the old playlists of 2026-12-25', () {
    const known = {
      'Rick and Morty',
      'Tennis',
      'Scott Joplin',
      'Nature',
      'Hey',
      'Hans Zimmer',
      'Adolescents',
      'Limp Bizkit',
    };
    String? artistNamed(String name) => known
        .where((a) => normalizeForSearch(a) == normalizeForSearch(name))
        .firstOrNull;
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('the song named after a soundtrack and a pipe', () {
      const channel = 'Rick and Morty - Official Music Channel';
      const work = 'Rick and Morty Official Soundtrack';
      expect(
        p(
          "$work | Don't Look Back - Kotomi & Ryan Elder | Rick and Morty",
          channel,
        ),
        (artist: 'Kotomi & Ryan Elder', title: "Don't Look Back"),
      );
      expect(p('$work | Borrowed Time - Tennis | Rick and Morty', channel), (
        artist: 'Tennis',
        title: 'Borrowed Time',
      ));
      // An artist music.db knows named first stays the artist.
      expect(p('$work | Tennis - Borrowed Time', channel), (
        artist: 'Tennis',
        title: 'Borrowed Time',
      ));
      expect(p("$work | Turnin' Turkey | Rick and Morty", channel), (
        artist: work,
        title: "Turnin' Turkey",
      ));
      // A track number and a version aren't names.
      expect(p("$work | 05 - Turnin' Turkey", channel).title, "Turnin' Turkey");
      expect(p("$work | Turnin' Turkey - Extended", channel), (
        artist: work,
        title: "Turnin' Turkey (Extended)",
      ));
      // Not a song: an artist, the whole release, an unknown work's anything.
      for (final rest in ['Hans Zimmer', 'Full Album', 'OST', '1 Hour']) {
        expect(
          p('Inception Soundtrack | $rest', 'x').title,
          'Inception Soundtrack',
        );
      }
      expect(
        p('Time - Inception Soundtrack | Hans Zimmer', 'x').artist,
        'Time',
      );
    });

    test('a title that names no song', () {
      for (final title in [
        'Official Soundtrack',
        'Soundtrack',
        'Original Motion Picture Soundtrack',
        'OST',
        'Official Music Video',
      ]) {
        expect(isGenericTitle(title), isTrue, reason: title);
      }
      // Radiohead's, Slyder's, Madonna's, India.Arie's.
      for (final title in [
        'Motion Picture Soundtrack',
        'Score',
        'Music',
        'Video',
        'The Chronicles of Myrtana Official Soundtrack',
      ]) {
        expect(isGenericTitle(title), isFalse, reason: title);
      }
    });

    test('"w Lyrics" goes as "with Lyrics" does', () {
      for (final tail in ['w Lyrics', 'w/ Lyrics', 'with Lyrics']) {
        final title = "I'll Be There For You $tail";
        expect(
          p('The Rembrandts - $title', 'x').title,
          "I'll Be There For You",
        );
        expect(titlesToMatch(title), contains("I'll Be There For You"));
      }
      expect(p('Koda Kumi - W', 'x').title, 'W');
    });

    test('a part\'s number, "Pt." or "Part", for matching', () {
      expect(titlesToMatch('Oxygene, Pt. 4'), contains('Oxygene, Part 4'));
      expect(
        titlesToMatch('Synesthesia, Part 3'),
        contains('Synesthesia, Pt. 3'),
      );
      expect(titlesToMatch('Part of Me'), ['Part of Me']);
    });

    test('a TV show\'s take and one from the artist\'s own film keep their '
        'bracket', () {
      const show = 'Good Old Fashioned Lover Boy (Top Of The Pops, 1977)';
      expect(p('Queen - $show', 'Queen Official').title, show);
      expect(requestTitleOfVideo(show, 'Queen'), show);
      const film = 'Rock And Roll All Nite (From Kiss eXposed)';
      expect(p('Kiss - $film', 'KISS').title, film);
      expect(requestTitleOfVideo(film, 'Kiss'), film);
      // The song itself still counts when music.db has it.
      expect(titlesToMatch(show), contains('Good Old Fashioned Lover Boy'));
      // Only where the song was used.
      for (final from in ['(From Shrek)', '(FIFA 12 Soundtrack)', '(1977)']) {
        expect(p('Kiss - Strutter $from', 'x').title, 'Strutter');
      }
    });

    test('"Title by Artist" on a fan\'s channel', () {
      expect(p('The Entertainer by Scott Joplin', 'karenkek2kek'), (
        artist: 'Scott Joplin',
        title: 'The Entertainer',
      ));
      // A short name may be the title's own word; a known artist's channel plays it itself.
      expect(p('Strangers by Nature', 'fan').title, 'Strangers by Nature');
      expect(p('The Entertainer by Scott Joplin', 'Tennis').artist, 'Tennis');
    });

    test('a channel that is the artist and more doesn\'t replace it', () {
      const video = 'Whitesnake - Here I Go Again (Official Music Video)';
      for (final channel in ['Whitesnake TV', 'WhitesnakeTV']) {
        expect(p(video, channel), (
          artist: 'Whitesnake',
          title: 'Here I Go Again',
        ));
      }
      // The channel spelling the name better still does.
      expect(
        p('Whitesnaké - Here I Go Again', 'White Snakes').artist,
        'White Snakes',
      );
    });

    test('an artist after a radio station\'s bracket, before a pipe', () {
      expect(
        p(
          'GTA V Radio [Channel X] The Adolescents | Amoeba',
          'GrandTheftRadioFM',
        ),
        (artist: 'The Adolescents', title: 'Amoeba'),
      );
      // An artist music.db doesn't know, and a song's own bracket.
      expect(
        p('GTA V Radio [Channel X] Youth Brigade | Sink', 'fan').artist,
        'fan',
      );
      expect(p('Teksański [Live] Hey | Woodstock', 'fan').artist, 'fan');
    });

    test('"oficjalne video" goes as "official video" does', () {
      expect(p('happysad - "Zanim pójdę" - oficjalne video', 'SP Records'), (
        artist: 'happysad',
        title: 'Zanim pójdę',
      ));
      expect(stripTrailingJunkSuffix('Hera oficjalny teledysk'), 'Hera');
    });

    test('a translation\'s note after " -- "', () {
      expect(
        p('Behind Blue Eyes - Limp Bizkit -- Tradução PT-BR e Clip.', 'x'),
        (artist: 'Limp Bizkit', title: 'Behind Blue Eyes'),
      );
      expect(p('Pink Floyd - The Wall -- Hey You', 'x').title, 'Hey You');
    });

    test('a guest\'s handle and the upload\'s "(LINK) (+podkład)"', () {
      expect(
        p('OH MY DAYUM ft. @Daym Drops', 'schmoyoho').title,
        'OH MY DAYUM ft. Daym Drops',
      );
      expect(p('Hey - List @Odra', 'x').title, 'List @Odra');
      const title = 'Piosenka o Długopisie (LINK) (+podkład)';
      expect(p(title, 'Dem3000').title, 'Piosenka o Długopisie');
      expect(requestTitleOfVideo(title), 'Piosenka o Długopisie');
    });
  });

  group('old playlists of 2026-12-25, batch 6', () {
    String? artistNamed(String name) => const {
      'rihanna': 'Rihanna',
      'rolling keys': 'Rolling Keys',
      'stray kids': 'Stray Kids',
    }[normalizeForSearch(name)];
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test(
      '"| X Cover" after a known artist\'s song is a cover, not the original',
      () {
        const music = "Rihanna - Don't Stop The Music";
        expect(p('$music | Rolling Keys Cover', 'Jonny Ross Music'), (
          artist: 'Rihanna',
          title: "Don't Stop The Music (Cover by Rolling Keys)",
        ));
        expect(p('$music | Piano Cover', 'x'), (
          artist: 'Rihanna',
          title: "Don't Stop The Music (Piano Cover)",
        ));
        // On the artist's own channel the pipe part names who is covered.
        expect(p('Rolling Keys - Umbrella | Rihanna Cover', 'Rolling Keys'), (
          artist: 'Rolling Keys',
          title: 'Umbrella',
        ));
      },
    );

    test("the artist's name again in another alphabet, then the title", () {
      expect(
        p("Stray Kids (스트레이키즈) '특 S-Class' Official Audio", 'JXS_BP Official'),
        (artist: 'Stray Kids', title: '특 S-Class'),
      );
      // A version's bracket, or one in the same alphabet, stays.
      expect(p('Stray Kids (Skz) Maniac', 'x').title, '(Skz) Maniac');
    });
  });

  group('old playlists of 2026-12-26, batch 7', () {
    String? artistNamed(String name) => const {
      'dua lipa': 'Dua Lipa',
      'blackpink': 'BLACKPINK',
      'kiss': 'Kiss',
      'cher': 'Cher',
      'do as infinity': 'Do As Infinity',
      'beauty queen': 'Beauty Queen',
      'tori amos': 'Tori Amos',
      'puddle of mudd': 'Puddle of Mudd',
      'ego': 'Ego',
    }[normalizeForSearch(name)];
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('"and" in a title is no credit of the artist before it', () {
      expect(p('Dua Lipa & BLACKPINK - Kiss and Make Up', 'Dua Lipa'), (
        artist: 'Dua Lipa & BLACKPINK',
        title: 'Kiss and Make Up',
      ));
      // Nobody before the dash is known: one known word after it isn't enough.
      expect(p('Nowi & Inni - Kiss and Make Up', 'x').artist, 'Nowi & Inni');
      expect(p('Kiss and Make Up - Dua Lipa & BLACKPINK', 'x'), (
        artist: 'Dua Lipa & BLACKPINK',
        title: 'Kiss and Make Up',
      ));
    });

    test('an instrument before "cover by"', () {
      expect(p('Pokemon - Littleroot Town (guitar cover by 怪盗v)', 'x'), (
        artist: '怪盗v',
        title: 'Littleroot Town',
      ));
      expect(p('Littleroot Town | Piano Cover by X', 'y').artist, 'X');
      expect(p('Air Guitar cover by X', 'x').title, 'Air Guitar');
    });

    test('the artist after the title on their "TV" channel', () {
      const title = 'Live It Up - Nicky Jam feat. Will Smith & Era Istrefi';
      expect(p('$title (Official Audio)', 'NickyJamTV'), (
        artist: 'Nicky Jam feat. Will Smith & Era Istrefi',
        title: 'Live It Up',
      ));
      expect(p(title, 'x').artist, 'Live It Up');
      expect(p('Kiss - Nicky Jam', 'NickyJamTV').artist, 'Kiss');
      expect(p('She Hates Me', 'Puddle Of Mudd TV').artist, 'Puddle of Mudd');
      // One word before "TV" may be any channel's.
      expect(p('She Hates Me', 'EGO TV').artist, 'EGO TV');
    });

    test('a last bracket naming the channel with others is the artist', () {
      const channel = 'Wojtek Szumanski';
      expect(p('Zegarek (Wojtek Szumański i MINT.)', channel), (
        artist: 'Wojtek Szumański i MINT.',
        title: 'Zegarek',
      ));
      expect(
        p('Zegarek (Wojtek Szumański & MINT. Remix)', channel).artist,
        channel,
      );
      expect(p('Zegarek (feat. MINT.)', channel).artist, channel);
    });

    test('a label\'s bracket, "odsłuch albumu", "HD" before a bracket', () {
      const bitches = 'The Prince Karma - Later Bitches [Ultra Music]';
      expect(p(bitches, 'Ultra Records').title, 'Later Bitches');
      expect(p(bitches, 'x').title, 'Later Bitches [Ultra Music]');
      expect(
        p('11. A - Pierwszego (oficjalny odsłuch albumu)', 'A').title,
        'Pierwszego',
      );
      expect(
        p('Miki Matsubara - Stay With Me HD (Club Mix)', 'x').title,
        'Stay With Me (Club Mix)',
      );
    });

    test('"<artist> / <title>" with one side a known artist', () {
      expect(p('Do As Infinity / Fukai Mori（Deep into the Forest）', 'avex'), (
        artist: 'Do As Infinity',
        title: 'Fukai Mori（Deep into the Forest）',
      ));
      // A medley on a known artist's channel, its part also some band's name.
      expect(p('Beauty Queen / Horses', 'Tori Amos'), (
        artist: 'Tori Amos',
        title: 'Beauty Queen / Horses',
      ));
      expect(slashReading('Kiss / Horses', artistNamed), isNull);
      expect(slashReading('Dua Lipa / Kiss', artistNamed), isNull);
    });

    test('a show and its episode in capitals, a quote never closed', () {
      expect(
        p(
          'The Runaways - Dead end Justice    STRANGER THINGS [S2-E7]  OST',
          'x',
        ).title,
        'Dead end Justice',
      );
      expect(p('„Margaret - „Byle Jak”', 'x'), (
        artist: 'Margaret',
        title: 'Byle Jak',
      ));
    });
  });

  group('old playlists of 2026-12-26, batch 8', () {
    String? artistNamed(String name) => const {
      'grimes': 'Grimes',
      'lizzy wizzy': 'Lizzy Wizzy',
      'ezra furman': 'Ezra Furman',
      'dawid podsiadlo': 'Dawid Podsiadło',
      'johnny cash': 'Johnny Cash',
      'big thief': 'Big Thief',
      'mary': 'Mary',
      'death': 'Death',
      'the weeknd': 'The Weeknd',
      'mariya takeuchi': '竹内まりや',
      '竹内まりや': '竹内まりや',
      '星野源': '星野源',
      'кино': 'Кино',
    }[normalizeForSearch(name)];
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('a soundtrack, the episode, then title and artist', () {
      const umbrella = 'The Umbrella Academy Soundtrack';
      expect(p('$umbrella | S01E01 | The Walker | FITZ |', 'Ugly Tuber'), (
        artist: 'FITZ',
        title: 'The Walker',
      ));
      // Both known: the title is still first.
      expect(p('$umbrella | S01E05 | Mary | BIG THIEF |', 'Ugly Tuber'), (
        artist: 'BIG THIEF',
        title: 'Mary',
      ));
      expect(p('$umbrella | S01E05 | Big Thief | Not', 'x'), (
        artist: 'Big Thief',
        title: 'Not',
      ));
      expect(
        p(
          'Sex Education SoundTrack | S02E04&08 I Can Change by Ezra Furman | '
              'SoundTrack Series',
          'SoundTrack Series',
        ),
        (artist: 'Ezra Furman', title: 'I Can Change'),
      );
      // The part after the title is the channel or junk, no artist.
      expect(
        p('$umbrella | S01E05 | Mary | Ugly Tuber', 'Ugly Tuber').artist,
        isNot('Mary'),
      );
      expect(
        p('$umbrella | S01E05 | One | Official Video', 'x').artist,
        isNot('Official Video'),
      );
    });

    test('"<title> by <artist>" after a soundtrack\'s name', () {
      const game = 'CYBERPUNK 2077 SOUNDTRACK';
      expect(
        p(
          '$game - DELICATE WEAPON by Grimes & Lizzy Wizzy (Official Video)',
          'Lakeshore Records',
        ),
        (artist: 'Grimes & Lizzy Wizzy', title: 'DELICATE WEAPON'),
      );
      expect(p('$game - Killed by Death', 'x').title, 'Killed by Death');
      expect(
        p(
          'Cyberpunk: Edgerunners — Ending Theme | Let You Down by Dawid '
              'Podsiadło | Netflix',
          'Cyberpunk 2077',
        ),
        (artist: 'Dawid Podsiadło', title: 'Let You Down'),
      );
      // Someone else playing it.
      expect(p('Some Band - Hurt by Johnny Cash', 'x').artist, 'Some Band');
      expect(
        p('Some Band - Hurt | Hurt by Johnny Cash', 'x').artist,
        isNot('Johnny Cash'),
      );
    });

    test('music.db\'s own title keeps its year', () {
      expect(
        titleCoreKey('Blue Monday 1988', keepYear: true),
        'blue monday 1988',
      );
      expect(titleCoreKeys('SKALINADA 1986'), ['skalinada 1986', 'skalinada']);
      expect(titleCoreKeys('Skalinada'), ['skalinada']);
    });

    test('outtakes and roughs are another recording, sessions alone not', () {
      expect(titleCoreKey('Dreams (Sessions, Roughs & Outtakes)'), isNull);
      expect(titleCoreKey('Dreams (Outtake)'), isNull);
      expect(titleCoreKey('Dreams (Rough Mix)'), isNull);
      expect(titleCoreKey('Dreams (The Sessions)'), 'dreams');
      expect(
        p('A - Dreams (Outtake 1976)', 'x').title,
        'Dreams (Outtake 1976)',
      );
    });

    test(
      'a cover whose performer is in the leading bracket or after a pipe',
      () {
        const lights =
            'Blinding Lights - The Weeknd | Japanese version (cover)';
        expect(p('【Rainych】 $lights', 'Rainych Ran'), (
          artist: 'Rainych',
          title: 'Blinding Lights (The Weeknd cover)',
        ));
        expect(
          p('【Vocaloid】 $lights', 'Rainych Ran').artist,
          isNot('Vocaloid'),
        );

        const love = 'Plastic Love - Mariya Takeuchi (Cover)';
        expect(p('$love | Millie Snow', 'MadpuppetStudio'), (
          artist: 'Millie Snow',
          title: 'Plastic Love (竹内まりや cover)',
        ));
        // Never the original, whoever plays it.
        expect(p(love, 'x').title, 'Plastic Love (cover)');
        expect(p('$love | Official Video', 'x').artist, '竹内まりや');
        expect(
          p('Some Band - Plastic Love (Cover) | Sofar London', 'x').artist,
          'Some Band',
        );
        expect(p("'Plastic Love' - 竹内まりや Cover by Riku Taira", 'x'), (
          artist: 'Riku Taira',
          title: "'Plastic Love' (竹内まりや cover)",
        ));
      },
    );

    test(
      '"||", a repeated name, "w/", AMV, a site, a channel in two alphabets',
      () {
        expect(p('КИНО || ПЕРЕМЕН!!!', 'mrPhakel'), (
          artist: 'КИНО',
          title: 'ПЕРЕМЕН!!!',
        ));
        expect(
          p('Hanumankind, Kalmi - Hanumankind – Big Dawgs | Prod. Kalmi', 'x'),
          (artist: 'Hanumankind, Kalmi', title: 'Big Dawgs'),
        );
        expect(p('sixteen666 - LOST w/ Polaroid Papi', 'x'), (
          artist: 'sixteen666 feat. Polaroid Papi',
          title: 'LOST',
        ));
        expect(p('sixteen666 - LOST w/ Lyrics', 'x').artist, 'sixteen666');
        expect(p('A x B - STAY (LYRIC) AMV CYBERPUNK', 'x').title, 'STAY');
        expect(p('Łona - Kaloryfer [www.example.net]', 'x').title, 'Kaloryfer');
        expect(p('Gen Hoshino - Pop Virus', '星野源 Gen Hoshino').artist, '星野源');
        expect(
          p('Gen Hoshino - Pop Virus', 'Gen Hoshino TV').artist,
          'Gen Hoshino',
        );
        expect(
          withoutFullReleaseMarker('World Is Yours (Full Album/Ep)'),
          'World Is Yours',
        );
      },
    );
  });

  group('old playlists of 2026-12-26, batch 9', () {
    String? artistNamed(String name) => const {
      'gala': 'Gala',
      'death': 'Death',
      'the anderson shelter': 'The Anderson Shelter',
    }[normalizeForSearch(name)];
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('a short artist after an episode, only when nothing follows', () {
      const series = 'Sex Education SoundTrack';
      expect(p('$series | S02E06 Freed From Desire by Gala', 'x'), (
        artist: 'Gala',
        title: 'Freed From Desire',
      ));
      expect(p('$series | S02E06 Stand by Me', 'x').title, isNot('Stand'));
      expect(p('$series | S02E06 Killed by Death | Motörhead', 'x'), (
        artist: 'Motörhead',
        title: 'Killed by Death',
      ));
      // Without an episode "by" may be the title's.
      expect(p('$series | Killed by Death', 'x').title, isNot('Killed'));
    });

    test('a pipe part naming where it was played live', () {
      expect(
        p('SunSay - Love Manifest | Live at Orange Room, Kyiv 2022', 'x').title,
        'Love Manifest (Live at Orange Room, Kyiv 2022)',
      );
    });

    test('"MV" before corner brackets, an artist without its "The"', () {
      expect(p('天野月子 MV『蝶』', 'x'), (artist: '天野月子', title: '蝶'));
      expect(p('Anderson Shelter  -Do It Again', 'Fan'), (
        artist: 'Anderson Shelter',
        title: 'Do It Again',
      ));
      expect(p('Someone Else  -Do It Again', 'Fan').artist, 'Fan');
    });
  });

  group('old playlists of 2026-12-27, batch 10', () {
    String? artistNamed(String name) =>
        const {'sobel': 'Sobel', 'sanah': 'sanah'}[normalizeForSearch(name)];
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('the first dash splits, whichever kind it is', () {
      const issues = 'Issues (Acoustic) - Live on V Hits Australia';
      expect(p('Julia Michaels – $issues', 'Julia Michaels'), (
        artist: 'Julia Michaels',
        title: issues,
      ));
      expect(p('#7 – Praca domowa - Sobel', 'x'), (
        artist: 'Sobel',
        title: '#7 – Praca domowa',
      ));
      expect(p('A _ B - Song', 'x'), (artist: 'A _ B', title: 'Song'));
    });

    test('a known artist in small letters before a title in quotes', () {
      expect(p('Sobel & sanah "Cześć, jak się masz?"', 'Sobel'), (
        artist: 'Sobel & sanah',
        title: 'Cześć, jak się masz?',
      ));
      expect(p('Sobel & someone "Cześć"', 'Fan').artist, 'Sobel');
      expect(p('Ballad of "Mack the Knife"', 'Fan').artist, 'Fan');
    });

    test('a track number without its dot, told by the zero', () {
      expect(p('01 Czajnik', 'Marcin Racki').title, 'Czajnik');
      for (final title in [
        '007',
        '99 Luftballons',
        '1979',
        '10 Songs',
        '07 zgłoś się',
      ]) {
        expect(p(title, 'x').title, title);
      }
      expect(p('03 Song', 'Someone - Topic').title, '03 Song');
      expect(
        p('04 Limited Sazabys - monolith', 'x').artist,
        '04 Limited Sazabys',
      );
    });

    test('a channel\'s handle as an artist of the credit', () {
      expect(p('@VIZEofficial  x Alan Walker – Space Melody', 'Alan Walker'), (
        artist: 'VIZE x Alan Walker',
        title: 'Space Melody',
      ));
      expect(p('@SPAMSODA', 'Cream Soda').title, '@SPAMSODA');
    });

    test('"Incl. Lyrics", "Video Song" and a lost "- YouTube" at the end', () {
      expect(
        p("Gigi D'Agostino - L'Amour Toujours Incl. Lyrics", 'x').title,
        "L'Amour Toujours",
      );
      expect(
        p('Neeve Nanna Video Song | Dance Raja Dance', 'x').title,
        'Neeve Nanna',
      );
      expect(p('Video Song', 'x').title, 'Video Song');
      expect(
        p('Fairy Tail Rising Ost   Extended   YouTube', 'x').title,
        'Fairy Tail Rising Ost Extended',
      );
    });
  });

  group('old playlists of 2026-12-29, batch 11', () {
    String? artistNamed(String name) => {
      'force of nature': 'Force of Nature',
      'gay dad': 'Gay Dad',
      'sum 41': 'Sum 41',
      normalizeForSearch('和楽器バンド'): '和楽器バンド',
      '恋': '恋',
      'kiss': 'Kiss',
    }[normalizeForSearch(name)];
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('a numbered place in a game is no artist', () {
      final map = p('Doom II OST - Map 23 - Bye Bye American Pie', 'x');
      expect(map.artist, 'Doom II OST');
      expect(map.title, 'Map 23 - Bye Bye American Pie');
      expect(p('Fifa 2000 Soundtrack - Gay Dad - Joy!', 'x').artist, 'Gay Dad');
      expect(p('NHL 2002 OST - Sum 41 - Fat Lip', 'x').artist, 'Sum 41');
      // An artist music.db doesn't know yet.
      expect(
        p('Mafia 2 Radio Soundtrack - The Champs - Tequila', 'x').artist,
        'The Champs',
      );
    });

    test('an anime, the song with its episode, then a known artist', () {
      expect(
        p(
          "Samurai Champloo - Same Ol' Thing (episode 26) - Force Of Nature",
          'chakabantou',
        ),
        (artist: 'Force Of Nature', title: "Same Ol' Thing"),
      );
      expect(
        p(
          "Samurai Champloo - Same Ol' Thing (episode 26) - Someone",
          'x',
        ).artist,
        'Samurai Champloo',
      );
      // Without the episode it may be a cover.
      expect(p('Some Fan - Song - Force Of Nature', 'x').artist, 'Some Fan');
    });

    test('a Japanese name before or after a slash', () {
      const song = (artist: '和楽器バンド', title: '千本桜');
      expect(p('和楽器バンド / 千本桜', 'avex'), song);
      expect(p('千本桜 / 和楽器バンド', 'avex'), song);
      // Two characters are any word; a Latin title is still not split.
      expect(slashReading('恋 / 千本桜', artistNamed), isNull);
      expect(slashReading('Kiss / Horses', artistNamed), isNull);
    });

    test('the record\'s size at the end', () {
      expect(
        p('Tullio De Piscopo – Stop Bajon (Primavera) 12" [1984]', 'x').title,
        'Stop Bajon (Primavera)',
      );
      expect(p('Someone - "Route 12"', 'x').title, 'Route 12');
    });
  });

  group('old playlists of 2026-12-29, batch 12', () {
    String? artistNamed(String name) => {
      'jungle': 'Jungle',
      'miley cyrus': 'Miley Cyrus',
    }[normalizeForSearch(name)];
    ({String artist, String title}) p(String title, String channel) =>
        parseYouTubeTrack(title, channel, artistNamed: artistNamed);

    test('"Never Ending Song" is no ending song', () {
      expect(
        p('Conan Gray - Never Ending Song (Official Music Video)', 'x').title,
        'Never Ending Song',
      );
      expect(p('Someone - Forever Ending Song', 'x').title, 'Forever');
    });

    test('the channel among the names before the dash is the artist', () {
      const title = 'Alok, The Chainsmokers & Mae Stephens - Jungle';
      expect(p('$title (Official Video)', 'Alok'), (
        artist: 'Alok, The Chainsmokers & Mae Stephens',
        title: 'Jungle',
      ));
      expect(p('Casio - Jungle', 'x'), (artist: 'Jungle', title: 'Casio'));
    });

    test('"Title by Artist" by the channel, however spaced', () {
      expect(p('SKÅL! by Miracle Of Sound', 'miracleofsound'), (
        artist: 'Miracle Of Sound',
        title: 'SKÅL!',
      ));
    });

    test('a " by " in a bracket credits another song', () {
      final parody = p(
        'Party In The CIA (Parody of "Party In The U.S.A." by Miley Cyrus) '
            '(Official 4K Video)',
        'alyankovic',
      );
      expect(parody.artist, 'alyankovic');
      expect(parody.title, startsWith('Party In The CIA'));
      expect(p('Song (Remix by Foo)', 'Foo').title, 'Song (Remix by Foo)');
    });

    test('only hashtags before the names', () {
      final read = p(
        '#ElectroSwing || Jamie Berry - Peeping Tom Feat. Rosie Harte',
        'Funky Panda™',
      );
      expect(read.artist, startsWith('Jamie Berry'));
      expect(read.title, startsWith('Peeping Tom'));
      expect(p('#Życzliwość | Kanał', 'x').title, 'Życzliwość');
    });

    test('a song before its game\'s soundtrack', () {
      expect(
        p(
          "Cruel Cruel World (Willie Nelson's Version) - "
              'Red Dead Redemption 2 Soundtrack',
          'x',
        ),
        (
          artist: 'Red Dead Redemption 2 Soundtrack',
          title: "Cruel Cruel World (Willie Nelson's Version)",
        ),
      );
      expect(p('Fairy Tail - Main Theme OST', 'x').artist, 'Fairy Tail');
    });

    test('the video\'s director is junk', () {
      expect(
        p('twocolors - Cynical (Directed by Specter Berlin)', 'x').title,
        'Cynical',
      );
    });

    group('faults of the owner\'s playlists, 2026-12-31', () {
      const artists = [
        'Ice Cube',
        'Nas',
        'The Andrews Sisters',
        'Dream Theater',
        'Flo Rida', //
        'Phoenix', 'Bloodywood', 'Fleetwood Mac', 'Pablopavo i Ludziki',
      ];
      String? named(String name) => artists
          .where((a) => normalizeForSearch(a) == normalizeForSearch(name))
          .firstOrNull;
      void reads(String title, String channel, String artist, String song) =>
          expect(parseYouTubeTrack(title, channel, artistNamed: named), (
            artist: artist,
            title: song,
          ), reason: title);

      test('a track number before a dash', () {
        reads('07 - Ice Cube - Hello', 'x', 'Ice Cube', 'Hello');
        reads(
          '4 - End In Sight - REGOLITH OST',
          'aji',
          'REGOLITH OST',
          'End In Sight',
        );
        reads('99 - Toto', 'x', '99', 'Toto');
      });

      test('the title before the artist', () {
        reads(
          'Nas is Coming - Nas (Prod. Dr. Dre)',
          'x',
          'Nas',
          'Nas is Coming',
        );
        reads('My House -Flo Rida (AUDIO ONLY)', 'x', 'Flo Rida', 'My House');
        reads(
          'Tonight - Phoenix (ft. Ezra Koenig)',
          'x',
          'Phoenix feat. Ezra Koenig',
          'Tonight',
        );
        // What follows the artist says it isn't the song itself.
        reads(
          'Ari - Bloodywood (REACTION)',
          'x',
          'Bloodywood',
          'Ari (REACTION)',
        );
        reads(
          'Dreams - Fleetwood Mac (Live)',
          'x',
          'Fleetwood Mac',
          'Dreams (Live)',
        );
      });

      test('a concert\'s place and date are the song\'s version', () {
        for (final tail in [
          ' - Żywiec, 29.06.2025',
          ', Żywiec , 28.06.2025',
          '- Żywiec , 28.06.2025)',
          ', 10.07.2025, Żywiec',
        ]) {
          reads('Hey - Beksa$tail', 'x', 'Hey', 'Beksa (Live in Żywiec 2025)');
        }
        reads(
          '„Karwoski”- Pablopavo i Ludziki, 10.07.2021, Jawor',
          'x',
          'Pablopavo i Ludziki',
          'Karwoski (Live in Jawor 2021)',
        );
        reads('Hey - Sic! 29.06.2025', 'x', 'Hey', 'Sic! 29.06.2025');
      });

      test('versions in a junk bracket, upload words after the title', () {
        reads(
          'CHVRCHES - Miracle (Hansa Session / Audio)',
          'CHVRCHES',
          'CHVRCHES',
          'Miracle (Hansa Session)',
        );
        reads(
          'Duo - Puede (En Vivo - Buenos Aires | Video Oficial)',
          'x',
          'Duo',
          'Puede (En Vivo - Buenos Aires)',
        );
        reads(
          'Gorillaz - Ants 🔊8D AUDIO🔊',
          'x',
          'Gorillaz',
          'Ants (8D AUDIO)',
        );
        reads(
          'Culture Beat - Mr. Vain (Original Radio Edit)',
          'x',
          'Culture Beat',
          'Mr. Vain',
        );
        reads(
          'David Bowie - Life On Mars? HQ AUDIO',
          'x',
          'David Bowie',
          'Life On Mars?',
        );
        reads(
          'Paul Young - Come Back (Official Video) Remastered Audio HD',
          'x',
          'Paul Young',
          'Come Back',
        );
        reads(
          'Eddie Japan - Albert Promo',
          'Eddie Japan',
          'Eddie Japan',
          'Albert',
        );
      });

      test('names a title or channel frames', () {
        reads('【Ado】レディメイド', 'Ado', 'Ado', 'レディメイド');
        reads('LUVVER /// VIBES (Official video)', 'LUVVER', 'LUVVER', 'VIBES');
        reads('Amazon Music presents: dodie - Now', 'x', 'dodie', 'Now');
        reads(
          'Gorillaz - Demon Days - Demon Days',
          'x',
          'Gorillaz',
          'Demon Days',
        );
        reads(
          'Andrews Sisters   Boogie Woogie Bugle Boy',
          'x',
          'Andrews Sisters',
          'Boogie Woogie Bugle Boy',
        );
        reads(
          'Metropolis - Part I: The Miracle',
          'Dream Theater',
          'Dream Theater',
          'Metropolis - Part I: The Miracle',
        );
        reads('Paramore - Part II', 'x', 'Paramore', 'Part II');
        reads(
          'LiSA『紅蓮華』-MUSiC CLiP-（テレビアニメ「鬼滅の刃」 オープニングテーマ）',
          'LiSA Official YouTube',
          'LiSA',
          '紅蓮華',
        );
        reads(
          'Jonas Jonaitis ir Ona Onaitė "Daina"',
          'x',
          'Jonas Jonaitis ir Ona Onaitė',
          'Daina',
        );
      });
    });
  });
}
