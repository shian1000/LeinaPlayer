import 'cover_credit.dart';
import 'feat_credit.dart';
import 'latin_names.dart';
import 'text_normalizer.dart';
import 'version_names.dart';
import 'youtube_video.dart';

/// The stages of importing (or previewing) a playlist, YouTube's or Spotify's: reading it,
/// reading it again for translated titles, asking for the original ones, looking for removed
/// videos, matching its tracks with music.db, saving it.
enum ImportStage { read, check, titles, removed, match, save }

/// A YouTube playlist as fetched for import.
class YouTubePlaylistData {
  const YouTubePlaylistData({
    required this.id,
    required this.name,
    required this.owner,
    required this.videos,
  });

  final String id;
  final String name;

  /// The channel that made the playlist, when known.
  final String? owner;
  final List<YouTubeVideo> videos;
}

/// The playlist id from a pasted link (`.../playlist?list=PL…`, or a watch link that carries
/// `&list=`), or a bare id; `null` when there's none. Same rules as MusicDatabase's
/// `extract_playlist_id()`.
String? extractPlaylistId(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final fromLink = RegExp(r'[?&]list=([\w-]+)').firstMatch(text);
  if (fromLink != null) return fromLink.group(1);
  return RegExp(r'^[\w-]+$').hasMatch(text) && !text.contains('/')
      ? text
      : null;
}

/// Artist and song title of a playlist video — a lite version of MusicDatabase's
/// `build_metadata_from_item()` (`src/utils/youtube/import_from_playlist.py`; ADR 0003): drops
/// emoji ([withoutEmoji]), "| channel" suffixes, hashtags and junk brackets ("(Official Video)", "[HD]", "(2019)"), takes
/// the artist from a "`<Artist> - Topic`" channel, else splits "Artist - Title" (a dash inside a
/// bracket doesn't split: "Summer Paradise (Future Funk - Vaporwave - Electronic Mix)"; a
/// " -- " goes first: "18.White House Records & Fisz -- Na sznurowadle - KODEX" is Fisz's
/// "Na sznurowadle", the label's compilation's track number and name dropped), else
/// "Artist: Title" when the part before the colon is the channel, an artist music.db knows or a
/// work's soundtrack ("Golden Sun Soundtrack: Isaac Battle Theme"), else uses the channel name.
/// "Title - Lyric Video (English / French)" — junk only after the separator — is the left part
/// by the channel. Real version markers (Remix, Live, feat., …) are
/// kept, with the rest of their bracket: "(Live @ Odra, Wrocław / ZORZA 2025)" isn't junk for its
/// year. An event's "`<event 2018> | <artist> | <song> | <channel>`" reads as that artist and
/// song. "Artist- Title", the dash glued to the artist, splits too, and a title in quotes
/// (`''Aniolek''`, „…”) loses them. Credits after the title go: a producer's ("prod. Sergiusz",
/// [withoutProducerCredits]) and players' (", gitara …"), and names listed after a junk bracket
/// ("FRKA (Official video), Kire Mitrev, Slavica Maras"); a guest ("gość Sarsa", " - feat. X -")
/// joins the artist as "feat.". "┃Cover by Raon Lee" names the performer (the channel when it is
/// that name's start). A bracket right after the artist's name at the start is its logo ("alt-J
/// (∆) Breezeblocks"), one in another alphabet after a Latin title its original ("SILHOUETTE
/// (シルエット)"), and "(Bob Dylan's 'Man Gave Names…')" names the song it's a version of.
/// A title in double quotes beside its artist is the song ([_splitQuoted]), a compilation named
/// first goes ("Fifa 2000 Soundtrack - Gay Dad - Joy!"), so does the channel naming itself at
/// the end ("… - BBC Arts", [_withoutChannelPart]), and so do a last part saying the upload has
/// subtitles ("… - English Sub & Singable Lyrics", [_withoutSubtitlePart]) and a leading square
/// bracket naming the game ("[ Fatal Frame 2 ] Chou - …", [_withoutLeadingWork]); a cover the channel plays described after the
/// dash is the channel's ([_styledCover]), and a pipe part made of the channel's words may be
/// the artist ([_channelPipeArtist]). A version after a pipe stays the title's ("| Sad Piano
/// Version" — [_pipeVersionAsBracket]), subtitles junk goes whole ("PL (polskie napisy)" —
/// [_withoutTrailingLyricsWords]) and a description between emoji at the end isn't the artist's
/// ("Held 🎵 Gothic Hip Hop 🎶" — [_withoutEmojiWrappedTail]).
///
/// With [artistNamed] (`SongCatalog.artistNamed`) — for names that are stored or asked for — a
/// video whose artist could only come from a channel music.db doesn't know as an artist is
/// read by [channelVideoReadings] ("General Woo U mom zivotu" by a fan's channel), a title that
/// is only a known artist takes its first hashtag as the song ("Łona #hot16challenge"), and
/// "The Cure | Talk Talk | Foghorn - muzyka na jesień" names those artists, "Daft Punk | Something
/// About Us | Pomplamoose" by the performer's channel is its cover ([_coverBetweenPipes]), so is
/// "where is my mind? - pixies (cover) by alicia widar", 'P3 Christine Live: AURORA "Believer"'
/// is AURORA's ([_showThenQuoted]), a version after a swapped upload's performer ("… - Martin
/// Miller & Kirk Fletcher - Live in Studio") is the song's; an unknown artist
/// that is only a stylised spelling of the channel's name takes the channel's
/// ([_channelSpelling]).
({String artist, String title}) parseYouTubeTrack(
  String videoTitle,
  String channel, {
  String? Function(String name)? artistNamed,
}) {
  final read = _readYouTubeTrack(videoTitle, channel, artistNamed);
  if (read.fromChannel) {
    if (_titleByChannel(read.title, channel) case final byChannel?) {
      return byChannel;
    }
  }
  if (artistNamed != null &&
      read.fromChannel &&
      artistNamed(read.artist.replaceFirst(_featSuffix, '')) == null) {
    if (read.hashtags.isNotEmpty) {
      if (artistNamed(read.title) case final artist?) {
        return (artist: artist, title: read.hashtags.first);
      }
    }
    final readings = channelVideoReadings(videoTitle, channel, artistNamed);
    if (readings.isNotEmpty) return readings.first;
  }
  if (artistNamed != null) {
    if (_channelSpelling(read.artist, channel, artistNamed) case final name?) {
      return (artist: name, title: read.title);
    }
  }
  return (artist: read.artist, title: read.title);
}

/// The channel's name as the artist, when [artist] — read from the title, one music.db
/// doesn't know ([artistNamed]) — is only a stylised spelling of it: "Šventinão bankuchenão –
/// Vãsaraš atostogaš" on the channel "Šventinis bankuchenas" is the band's "Vãsaraš atostogaš"
/// (2026-12-10). The channel is read without " - Topic" or an affix ([_cleanChannel]); both
/// names are compared by their letters only, without diacritics, and must be alike
/// ([_channelSpellingMinSimilarity]) but not equal, the shorter one with at least
/// [_channelSpellingMinLetters] letters ("Kina" / "Kino" stay). A guest's "feat. X" stays.
/// `null` otherwise — an unrelated channel ("Zas - Cepelinai" on "Dat Guy"), an artist music.db
/// knows, the artist's own Topic / VEVO channel, a channel music.db doesn't know that is the
/// artist's name with more after it ("Whitesnake TV"). MusicDatabase's
/// `channel_spelling_reading()`.
String? _channelSpelling(
  String artist,
  String channel,
  String? Function(String name) artistNamed,
) {
  final guest = _featSuffix.firstMatch(artist);
  final main = guest == null ? artist : artist.substring(0, guest.start);
  if (main.trim().isEmpty || artistNamed(main) != null) return null;
  final cleaned = _cleanChannel(
    channel.replaceFirst(RegExp(r'\s*-\s*topic$', caseSensitive: false), ''),
  );
  final name = withoutTvSuffix(cleaned) ?? cleaned;
  final asked = _lettersKey(main);
  final named = _lettersKey(name);
  // "Bednarek - Cisza" on "Kamil Bednarek Official": the surname alone.
  final known =
      asked.length >= _channelSpellingMinLetters &&
          normalizeForSearch(name).endsWith(' ${normalizeForSearch(main)}')
      ? artistNamed(name) ?? _otherAlphabetName(name, main, artistNamed)
      // "Gen Hoshino - Pop Virus" on "星野源 Gen Hoshino": both spellings, music.db knowing the other.
      : _otherAlphabetName(name, main, artistNamed);
  if (known != null) return guest == null ? known : '$known${guest.group(0)!}';
  if (asked.isEmpty ||
      named.isEmpty ||
      asked == named ||
      asked == _lettersKey(channel)) {
    return null;
  }
  final shorter = asked.length < named.length ? asked.length : named.length;
  if (shorter < _channelSpellingMinLetters) return null;
  if (levenshteinSimilarity(asked, named) < _channelSpellingMinSimilarity) {
    return null;
  }
  final channelArtist = artistNamed(name);
  if (channelArtist == null &&
      '${normalizeForSearch(name)} '.startsWith(
        '${normalizeForSearch(main)} ',
      )) {
    return null;
  }
  final spelled = channelArtist ?? name;
  return guest == null ? spelled : '$spelled${guest.group(0)!}';
}

/// The artist music.db knows by what a [channel]'s name says beside [name], in another alphabet
/// ("星野源 Gen Hoshino", "Перемотка / Peremotka"); `null` otherwise.
String? _otherAlphabetName(
  String channel,
  String name,
  String? Function(String name) artistNamed,
) {
  final own = RegExp(RegExp.escape(name.trim()), caseSensitive: false);
  if (!own.hasMatch(channel)) return null;
  final other = channel.replaceFirst(own, ' ').replaceAll(_edgePunctuation, '');
  return other.isEmpty ||
          _latinLetter.hasMatch(other) == _latinLetter.hasMatch(name)
      ? null
      : artistNamed(other);
}

final _edgePunctuation = RegExp(r'^[\s/|()\-–—]+|[\s/|()\-–—]+$');

/// "WHAT I LIVE FOR by Rob Bailey & The Hustle Standard" on The Hustle Standard's channel
/// (playlist of 2026-12-18): "Title by Artist", the artist the channel or a joined credit
/// naming it ([artistCreditParts]) — the title before " by ". Only the channel's own name
/// counts, so "Killed by Death" on Motörhead's channel stays one title. `null` otherwise.
/// So is one in the last bracket starting with the channel's name: "Zegarek (Wojtek Szumański i
/// MINT.)" on Wojtek Szumański's (2026-12-26) — never a version's or cover's bracket.
({String artist, String title})? _titleByChannel(String title, String channel) {
  if (_trailingBracket.firstMatch(title) case final bracket?
      when bracket.start > 0) {
    final artist = bracket.group(1)!.trim();
    final first = artistCreditParts(artist)?.first ?? artist;
    // Not "Intro (No Doubt / Rock Steady)": the artist and the album.
    if (_namesChannel(first, channel) &&
        !artist.contains('/') &&
        versionKindOf(artist) == null &&
        readCoverCredit(title) == null) {
      return (artist: artist, title: title.substring(0, bracket.start).trim());
    }
  }
  for (final by in _byWords(title)) {
    final song = title.substring(0, by.start).trim();
    final artist = title.substring(by.end).trim();
    if (song.isEmpty || artist.isEmpty) continue;
    if (_namesChannel(artist, channel)) return (artist: artist, title: song);
  }
  return null;
}

/// Whether [credit], or one of the names joined in it, is the [channel]'s name, however spaced
/// ("Miracle Of Sound" on "miracleofsound", 2026-12-29).
bool _namesChannel(String credit, String channel) {
  String key(String name) => normalizeForSearch(name).replaceAll(' ', '');
  final name = key(_cleanChannel(channel));
  return name.isNotEmpty &&
      [
        credit,
        ...?artistCreditParts(withoutFeatCredits(credit) ?? credit),
      ].any((part) => key(part) == name);
}

final _byWord = RegExp(r'\s+by\s+', caseSensitive: false);

/// The " by "s of [title] outside brackets: '(Parody of "…" by Miley Cyrus)' credits another song.
Iterable<RegExpMatch> _byWords(String title) =>
    _byWord.allMatches(title).where((by) => _depthAt(title, by.start) == 0);

// MusicDatabase's SONG_REQUEST_CHANNEL_SPELLING_MIN_SIMILARITY / _MIN_LETTERS.
const _channelSpellingMinSimilarity = 0.8;
const _channelSpellingMinLetters = 6;
final _notLetter = RegExp(r'\P{L}', unicode: true);

/// [name] normalised ([normalizeForSearch]: no diacritics, lower case) with letters only.
String _lettersKey(String name) =>
    normalizeForSearch(name).replaceAll(_notLetter, '');

/// Other readings of a video whose artist [parseYouTubeTrack] could only take from the channel,
/// for when its reading names no song — a lite part of MusicDatabase's title parsing (ADR 0003):
/// the title starting with a whole artist name ("renata przemyk bo jesli tak ma byc" by
/// "thericeburner" is "bo jesli tak ma byc" by Renata Przemyk), longest name first, also past a
/// second artist joined to it ("Łona i Webber Wyślij sobie pocztówkę" by a label), and an
/// artist in the trailing bracket ("Wonderful Life (Smith & Burrows)" by "Peaky Blinders").
/// First, for a channel that isn't a known artist, "The Entertainer by Scott Joplin".
/// [artistNamed] says which artist goes by a name (`SongCatalog.artistNamed`): only a name
/// music.db knows counts, so a title's first words aren't taken for an artist otherwise.
List<({String artist, String title})> channelVideoReadings(
  String videoTitle,
  String channel,
  String? Function(String name) artistNamed,
) {
  final read = _readYouTubeTrack(videoTitle, channel, null);
  if (!read.fromChannel) return const [];
  final readings = <({String artist, String title})>[];
  final words = read.title.split(' ');
  if (artistNamed(read.artist) == null && !words.any(_playsWord.hasMatch)) {
    if (titleByKnownArtist(read.title, artistNamed) case final by?) {
      readings.add(by);
    }
  }
  for (var i = words.length - 1; i > 0; i--) {
    if (artistNamed(words.take(i).join(' ')) case final artist?) {
      final after = words.skip(i).join(' ');
      if (_withoutOtherAlphabetName(words.take(i).join(' '), after)
          case final song?) {
        readings.add((artist: artist, title: song));
      }
      final rest = after.split(' ');
      // "Łona i Webber Wyślij sobie pocztówkę": a second artist joined to the first one.
      if (rest.length > 2 && _artistJoiner.hasMatch(rest.first)) {
        for (var j = rest.length - 1; j > 1; j--) {
          if (artistNamed(rest.sublist(1, j).join(' ')) != null) {
            readings.add((artist: artist, title: rest.skip(j).join(' ')));
            break;
          }
        }
      }
      // "Ana Vidovic plays Asturias by Isaac Albéniz …": the artist playing it.
      if (rest.length > 1 && _playsWord.hasMatch(rest.first)) {
        readings.add((artist: artist, title: rest.skip(1).join(' ')));
      }
      readings.add((artist: artist, title: rest.join(' ')));
    }
  }
  final bracket = _trailingBracket.firstMatch(read.title);
  if (bracket != null && bracket.start > 0) {
    if (artistNamed(bracket.group(1)!) case final artist?) {
      readings.add((
        artist: artist,
        title: read.title.substring(0, bracket.start).trim(),
      ));
    }
  }
  return readings;
}

/// "The Entertainer by Scott Joplin", "Afterlife by Thai McGrath ft. JustCosplaySings (89.7 Growl
/// FM)": the title and the artist after its last " by ", one music.db knows or a joined credit
/// naming one ([artistNamed]) — of eight letters or more, so "Killed by Death" or "Strangers by
/// Nature" stay titles; `null` otherwise. Only for a title whose other names say no performer: "Hurt
/// by Johnny Cash" after another artist's name is a cover.
///
/// [anyLength]: a shorter name counts too, when it is itself an artist music.db knows.
({String artist, String title})? titleByKnownArtist(
  String title,
  String? Function(String name) artistNamed, {
  bool anyLength = false,
}) {
  final by = _byWords(title).lastOrNull;
  if (by == null || by.start == 0) return null;
  final name = title.substring(by.end).replaceFirst(_trailingBracket, '');
  return anyLength && artistNamed(name) != null ||
          _lettersKey(name).length >= 8 && _namesKnownArtist(name, artistNamed)
      ? (
          artist: artistNamed(name) ?? name,
          title: title.substring(0, by.start).trim(),
        )
      : null;
}

/// "(스트레이키즈) '특 S-Class'" after "Stray Kids" (2026-12-25) is "특 S-Class": [rest] of a title
/// without a leading bracket in another alphabet than [artist]'s — the name again — and without
/// the quotes around what is left. `null` without such a bracket.
String? _withoutOtherAlphabetName(String artist, String rest) {
  final bracket = _anyBracket.matchAsPrefix(rest);
  if (bracket == null) return null;
  final name = bracket.group(1)!;
  if (_lettersKey(name).isEmpty ||
      _latinLetter.hasMatch(name) == _latinLetter.hasMatch(artist) ||
      versionKindOf(name) != null) {
    return null;
  }
  final song = rest
      .substring(bracket.end)
      .trim()
      .replaceFirstMapped(_quoted, (m) => m.group(1)!)
      .trim();
  return normalizeForSearch(song).isEmpty ? null : song;
}

({String artist, String title, bool fromChannel, List<String> hashtags})
_readYouTubeTrack(
  String videoTitle,
  String channel,
  String? Function(String name)? artistNamed,
) {
  // Before [withoutEmoji], which joins runs of spaces.
  if (!videoTitle.contains(_spacedDashAnywhere) &&
      !_lyricsBetween.hasMatch(videoTitle) &&
      artistNamed != null) {
    final name = withoutEmoji(videoTitle.split(_lostDash).first);
    // "Andrews Sisters   Boogie Woogie Bugle Boy": The Andrews Sisters.
    if ((artistNamed(name) ?? artistNamed('The $name')) != null) {
      videoTitle = videoTitle.trim().replaceAll(_lostDash, ' - ');
    }
  }
  videoTitle = foldStyledLetters(
    _orIfEmpty(
      withoutEmoji(_withoutEmojiWrappedTail(videoTitle, channel)),
      videoTitle,
    ),
  );
  // "WE BUTTER THE BREAD WITH BUTTER - N!CE (2021) // Official Music Video // AFM Records".
  videoTitle = _doubleSlashAsPipe(videoTitle)
      // "MASS OF THE FERMENTING DREGS ー Sugar": a long vowel mark standing alone is a dash.
      .replaceAll(' ー ', ' - ');
  channel = foldStyledLetters(_orIfEmpty(withoutEmoji(channel), channel));
  final numbered = videoTitle.contains(_dashedTrackNumber);
  var title = videoTitle
      .replaceAllMapped(_doubledBracket, (m) => '(${m.group(1)!})')
      // "(En Vivo - Buenos Aires | Video Oficial)": a pipe inside a bracket cuts nothing.
      .replaceAllMapped(_anyBracket, (m) => m[0]!.replaceAll(' | ', ' / '))
      .replaceFirst(_trackNumber, '')
      .replaceFirst(_dashedTrackNumber, '')
      .replaceFirst(_presents, '');
  // "Na Kolana - Żywiec, 29.06.2025": the concert goes back to the song as its version.
  String? concert;
  title = title.replaceFirstMapped(_concertTail, (m) {
    concert = 'Live in ${m[1] ?? m[4]} ${m[2] ?? m[3]}';
    return '';
  });
  String? coverBy;
  title = title.replaceFirstMapped(_coverBy, (m) {
    coverBy = m.group(1)!.trim();
    return '';
  }).trim();
  if (coverBy == null) {
    title = title.replaceFirstMapped(_byAfterCoverCredit, (m) {
      final credit = m.group(1)!;
      final performer = m.group(3)!.trim();
      if (readCoverCredit('x $credit') case (title: _, performer: null)
          when m.group(2) != '|' ||
              artistNamed != null &&
                  _namesPerformerAfterCover(
                    title.substring(0, m.start),
                    performer,
                    artistNamed,
                  )) {
        coverBy = performer;
        return credit;
      }
      return m.group(0)!;
    }).trim();
  }
  if (coverBy == null) {
    if (_bracketedPerformer.firstMatch(title) case final m?
        when _startsChannelName(m.group(1)!, channel)) {
      coverBy = m.group(1)!.trim();
      title = '${m.group(2)!.trim()} (cover)';
    }
  }
  if (coverBy == null && artistNamed != null) {
    title = _pipedCover(title, channel, artistNamed) ?? title;
  }
  if (bulletedTitle(title, channel, artistNamed) case (
    :final artist,
    title: final song,
  )) {
    title = '$artist - $song';
  }
  // "NAVIBAND || VOLNY CHOR - ПАД ДУБАМ" on NAVIBAND's channel: two artists joined by "||"
  // (playlist "Czornobajiwka", 2026-12-22).
  title = title
      .replaceFirstMapped(
        _doublePipedArtists,
        (m) =>
            normalizeForSearch(m.group(1)) ==
                normalizeForSearch(_cleanChannel(channel))
            ? '${m.group(1)!} & '
            : m.group(0)!,
      )
      .replaceAll(_doublePipe, ' | ')
      .replaceFirst(_hashtagsBeforeNames, '');
  if (_creditAfterPipe.firstMatch(title) case final m?) {
    title = '${m.group(1)!.trim()} - ${m.group(2)!.trim()}';
  } else if (_splitEventPipes(title, channel) case (final artist, final song)) {
    title = '$artist - $song';
  } else if (_channelPipeArtist(title, channel, artistNamed) case (
    final artist,
    final song,
  )) {
    title = '$artist - $song';
  } else if (_songOfSoundtrackPipe(title, channel, artistNamed) case (
    :final work,
    :final artist,
    title: final song,
  )) {
    title = '${artist ?? work} - $song';
  } else if (artistNamed != null) {
    title =
        _coverBetweenPipes(title, channel, artistNamed) ??
        _pipedArtists(title, artistNamed) ??
        _knownArtistPipe(title, channel, artistNamed) ??
        _pipePartWithArtist(title, channel, artistNamed) ??
        title;
  }
  title = _pipeVersionAsBracket(title).replaceAll(_pipeSuffix, '');
  title = _withoutUploadJunk(
    _withoutLabelBracket(_withoutJunkBrackets(title), channel),
  );
  title = _withoutDoubleDashNote(title) ?? title;
  final withHashtags = title;
  final hashtags = [
    for (final tag in _hashtag.allMatches(withHashtags))
      if (tag.group(0)!.substring(1) case final word when word.isNotEmpty) word,
  ];
  // "Vavan Noggano - #НЕКОРОНА" (playlist "Ну пиздець!", 2026-12-18): a hashtag that is the
  // whole part after the dash is the song's title — music.db's "#НЕКОРОНА".
  final hashtagTitle = switch (_splitSpaced(title)) {
    (_, final right) => normalizeForSearch(
      right.replaceAll(_hashtag, ' '),
    ).isEmpty,
    null => false,
  };
  if (!hashtagTitle) {
    title = title.replaceAll(_hashtag, ' ').replaceAll(_spaces, ' ').trim();
  }
  // A title that is nothing but hashtags ("#Życzliwość") is their words.
  if (title.isEmpty) {
    title = withHashtags.replaceAll('#', ' ').replaceAll(_spaces, ' ').trim();
  }

  final topic = RegExp(r'\s*-\s*topic$', caseSensitive: false);
  String artist;
  String song;
  var fromChannel = false;
  // The artist was read from the title, before a dash ("Kayah - Bregovic -Byłam Różą").
  var fromTitle = false;
  // The title came first ("Nas is Coming - Nas"): an artist's name at its start is the song's.
  var titleFirst = false;
  if (topic.hasMatch(channel)) {
    artist = channel.replaceAll(topic, '').trim();
    song = title;
  } else if (_splitDoubleDash(title) case (final left, final right)) {
    artist = _withoutLabel(left, channel);
    song = right;
    fromTitle = true;
  } else {
    title = title.replaceFirst(_zeroTrackNumber, '');
    title = _withoutSubtitlePart(title) ?? title;
    title = _withoutTrailingLyricsWords(title) ?? title;
    title = _withoutLeadingWork(title, artistNamed) ?? title;
    final withoutChannel = _withoutChannelPart(title, channel);
    title = withoutChannel ?? title;
    final quoted = _splitQuoted(title, artistNamed);
    final dashed = quoted == null
        ? _withoutCompilation(
            _splitSpaced(title, artistNamed) ?? _splitGlued(title),
            artistNamed,
          )
        : null;
    final colon = quoted == null && dashed == null
        ? _splitColon(title, channel, artistNamed)
        : null;
    final tight = quoted == null && dashed == null && colon == null
        ? _splitTightDash(title, channel, artistNamed)
        : null;
    final split = _dashedPart(dashed, channel, artistNamed)
        ? null
        : quoted ??
              dashed ??
              colon ??
              tight ??
              _splitBeforeTitle(title, artistNamed) ??
              _splitSpacedDot(title, artistNamed) ??
              _splitSlashOnLabel(title, channel, artistNamed) ??
              (withoutChannel == null ? null : _splitPerforms(title)) ??
              _splitAroundLyrics(title, artistNamed);
    // "Cyberpunk: Edgerunners - I Really Want To Stay At Your House - 80s Cover (feat. …)" by
    // Levi Doron, whom music.db knows: the work, the song, the channel's cover.
    final workCover =
        dashed == null ||
            artistNamed == null ||
            !(artistNamed(dashed.$1)?.endsWith('[OST]') ?? true) ||
            artistNamed(_cleanChannel(channel)) == null
        ? null
        : _coverPart.firstMatch(dashed.$2);
    final styledCover = split == null
        ? null
        : _styledCover(split.$1, split.$2, channel, artistNamed);
    if (workCover != null) {
      artist = _cleanChannel(channel);
      song = workCover.group(1)!;
    } else if (styledCover case (:final guest, :final original)) {
      final name = _channelArtist(channel, videoTitle, artistNamed);
      artist = guest == null ? name : '$name feat. $guest';
      song = original == null ? split!.$1 : '${split!.$1} ($original cover)';
    } else if (coverBy case final performer?) {
      final name = _cleanChannel(channel);
      final normalizedName = normalizeForSearch(name);
      final normalizedPerformer = normalizeForSearch(performer);
      artist =
          normalizedName.isNotEmpty &&
              (normalizedPerformer == normalizedName ||
                  normalizedPerformer.startsWith('$normalizedName '))
          ? name
          : performer;
      song = split?.$2 ?? title;
      // "Radiohead - Creep | Cover by X": the original's artist, when music.db knows it.
      final original = split == null ? null : artistNamed?.call(split.$1);
      if (original != null && readCoverCredit(song) == null) {
        song = '$song ($original cover)';
      } else if (split != null && original == null && artistNamed != null) {
        // "where is my mind? - pixies (cover) by alicia widar" (playlist "Pidvallia",
        // 2026-12-20, sent as her "pixies (cover)"): the title first, then the original's
        // artist music.db knows with the credit.
        final covered =
            switch (readCoverCredit(split.$2)) {
              (:final title, performer: null) => artistNamed(title),
              _ => null,
            } ??
            // "'Plastic Love' - 竹内まりや Cover by Riku Taira" (2026-12-26).
            _artistAfterTitle(split.$1, split.$2, artistNamed);
        if (covered != null) song = '${split.$1} ($covered cover)';
      }
    } else {
      fromChannel = split == null || _isJunkOnly(split.$2, split.$1, channel);
      if (split != null && fromChannel) {
        artist = _channelArtist(channel, videoTitle, artistNamed);
        song = split.$1;
      } else {
        artist = split?.$1 ?? _channelArtist(channel, videoTitle, artistNamed);
        song = split?.$2 ?? title;
        fromTitle = split != null;
        // "Alok, The Chainsmokers & Mae Stephens - Jungle" on Alok's channel (2026-12-29): the
        // artists first, though music.db knows a Jungle.
        if ((split == null ? null : dashed ?? tight) case final swappable?
            when artistNamed != null && !_namesChannel(swappable.$1, channel)) {
          if (_swappedCover(swappable.$1, swappable.$2, channel, artistNamed)
              case (:final performer, :final cover)) {
            artist = performer;
            song = cover;
          } else if (_trailingVersionPart(swappable.$2)
              case (final performer, final version)
              when _artistAfterTitle(swappable.$1, performer, artistNamed) !=
                  null) {
            // "Get Lucky (Daft Punk & Pharrell Williams Cover) - Martin Miller & Kirk
            // Fletcher - Live in Studio" (playlist "Pidvallia", 2026-12-20, sent with the
            // version in the artist): the version after the performer is the song's.
            artist = _artistAfterTitle(swappable.$1, performer, artistNamed)!;
            song = '${swappable.$1} ($version)';
          } else if (_artistAfterTitle(swappable.$1, swappable.$2, artistNamed)
              case final named?) {
            artist = named;
            titleFirst = true;
            // "[MAD] Plastic Love - Mariya Takeuchi (Cover)": never her own recording, nor is
            // "… - Bloodywood (REACTION)" the song.
            final bracket = _trailingBracket.firstMatch(swappable.$2)?[1];
            song = readCoverCredit(swappable.$2) != null
                ? '${swappable.$1} (cover)'
                : bracket != null && versionKindOf(bracket) != null
                ? '${swappable.$1} (${bracket.trim()})'
                : swappable.$1;
          } else if ((_namesTvChannel(swappable.$2, channel) ||
                  // "4 - End In Sight - REGOLITH OST": a track number, so the track first.
                  (numbered || _versionBracket.hasMatch(swappable.$1)) &&
                      _compilationName.hasMatch(swappable.$2)) &&
              artistNamed(withoutFeatCredits(swappable.$1) ?? swappable.$1) ==
                  null) {
            artist = swappable.$2;
            song = swappable.$1;
          }
        }
      }
    }
  }
  // "„Margaret - „Byle Jak”" (2026-12-26): a quote opened before the artist, never closed.
  artist = artist.replaceFirst(_unclosedQuote, '');
  artist = withoutUploaderPhrase(artist) ?? artist;
  if (artistNamed != null) {
    artist = withoutSlogan(artist, artistNamed) ?? artist;
  }
  if (!titleFirst) song = _stripArtist(song, artist);
  // "Hanumankind, Kalmi - Hanumankind – Big Dawgs": one name of the credit again.
  if (_splitSpaced(song) case (final again, final rest)
      when fromTitle &&
          (artistCreditParts(artist) ?? const []).any(
            (part) => normalizeForSearch(part) == normalizeForSearch(again),
          )) {
    song = rest;
  }
  // "Gorillaz - Demon Days - Demon Days": the album named like its song.
  if (_splitSpaced(song) case (final album, final track)
      when normalizeForSearch(album) == normalizeForSearch(track)) {
    song = track;
  }
  song = withoutProducerCredits(song).replaceFirst(_playerCredit, '').trim();
  if (_guestCredit.firstMatch(song) case final guest? when guest.start > 0) {
    artist = '$artist feat. ${guest.group(1)!.trim()}';
    song = song.substring(0, guest.start).trim();
  }
  song = stripTrailingJunkSuffix(
    _stripJunkTail(
      song,
      artist,
    ).replaceFirst(_uploadNote, '').replaceFirst(_trailingOfficial, ''),
  ).replaceAll(_doubleQuotes, '').trim();
  // "MINMI - imacoco MINMI feat.T-SPICE official Music Video" (playlist "Ну пиздець!",
  // 2026-12-18): the artist named again after the title, with the guest.
  if (fromTitle && artist.isNotEmpty) {
    final again = RegExp(
      '^(.*\\S)\\s+${RegExp.escape(artist)}\\s+'
      r'(?:(?:feat|ft)\.\s*|(?:feat|ft|featuring)\s+)(\S.*)$',
      caseSensitive: false,
    ).firstMatch(song);
    if (again != null) {
      artist = '$artist feat. ${again[2]!.trim()}';
      song = again[1]!.trim();
    }
  }
  if (gluedCollaborator(song) case (:final guest, title: final rest)
      when fromTitle && !title.contains(_twoDashesBefore)) {
    artist = '$artist feat. $guest';
    song = rest;
  }
  song = song.replaceFirstMapped(_quoted, (m) => m.group(1)!).trim();
  song = _withoutOriginalName(song);
  if (song.isEmpty) song = title;
  if (concert != null && readVersion(song) == null) song = '$song ($concert)';
  return (
    artist: artist,
    title: song,
    fromChannel: fromChannel,
    hashtags: hashtags,
  );
}

// '"Minsk-Mensk" - new video by N.R.M.' (playlist "Nowa rzeczywistość", 2026-12-19): the
// uploader's words before the artist's name.
final _uploaderPhrase = RegExp(
  r'^(?:(?:the\s+)?(?:brand\s+)?(?:new|latest|official)\s+)?(?:music\s+)?'
  r'(?:video|videoclip|clip|single|song|track)\s+(?:by|from)\s+(?=\S)',
  caseSensitive: false,
);

/// [artist] without an uploader's words before the name ("new video by N.R.M.", "official
/// video by X"); `null` when it has none or nothing would be left.
String? withoutUploaderPhrase(String artist) {
  final m = _uploaderPhrase.firstMatch(artist.trim());
  if (m == null) return null;
  final rest = artist.trim().substring(m.end).trim();
  return normalizeForSearch(rest).isEmpty ? null : rest;
}

// "Упершыню па-беларуску! Маргарыта Ляўчук": a slogan, then a name's first letter.
final _slogan = RegExp(r'^(.*\S)!\s+(?=[\p{L}\p{N}])', unicode: true);

/// [artist] without a slogan before the name ("Упершыню па-беларуску! Маргарыта Ляўчук feat.
/// Nizkiz", 2026-12-23): only when the name after the last "! " (without a "feat.") is an artist
/// music.db knows ([artistNamed]), and neither the whole nor what comes before is one — "Panic!
/// At The Disco" and "Wham! …" stay. `null` otherwise.
String? withoutSlogan(
  String artist,
  String? Function(String name) artistNamed,
) {
  final m = _slogan.firstMatch(artist.trim());
  if (m == null) return null;
  bool known(String name) =>
      artistNamed(withoutFeatCredits(name) ?? name) != null;
  final rest = artist.trim().substring(m.end);
  return known(artist) || known(m.group(1)!) || !known(rest) ? null : rest;
}

/// [title] with its " // " as pipes; as it is when a pipe comes before them or the only dash after
/// ("Dead Air // Halloween 1998 - Retro Player One"), where cutting there would lose a name.
String _doubleSlashAsPipe(String title) {
  final first = _doubleSlash.firstMatch(title);
  if (first == null) return title;
  final before = title.substring(0, first.start);
  return before.contains(_pipe) ||
          _splitSpaced(before) == null &&
              _splitSpaced(title.substring(first.end)) != null
      ? title
      : title.replaceAll(_doubleSlash, ' | ');
}

// "┃" / "｜" glued to the text are pipes too ("SILHOUETTE (シルエット)┃Cover by Raon Lee").
final _pipeSuffix = RegExp(r'(?:\s+\||\s*[┃｜]).*$');
final _pipe = RegExp(r'\s+\|\s+|\s*[┃｜]\s*');
final _trailingPipe = RegExp(r'\s+\|$');
final _doubleSlash = RegExp(r'(?<=\S)\s+//\s+(?=\S)');
final _year = RegExp(r'\b(?:19|20)\d{2}\b');

final _playsWord = RegExp(r'^(?:plays?|performs?)$', caseSensitive: false);

/// A word joining two artists' names at a title's start ([channelVideoReadings]).
final _artistJoiner = RegExp(
  r'^(?:i|x|&|\+|and|oraz|ir|feat\.?|ft\.?|featuring)$',
  caseSensitive: false,
);

// "((Videoclip))": a bracket doubled — the brackets' rules see one.
final _doubledBracket = RegExp(r'\(\(([^()]*)\)\)');
// "18.White House Records & Fisz -- …": a compilation's track number.
final _trackNumber = RegExp(r'^\s*\d{1,3}\.\s*(?=\p{L})', unicode: true);
// "07 - Ice Cube - Hello", "4 - End In Sight - REGOLITH OST" (2026-12-31): one before a dash, when
// another dash still splits the names ("365 - Apollo Brown" is that song).
final _dashedTrackNumber = RegExp(
  r'^\s*\d{1,2}\s*[-–—]\s+(?=\p{L}.*\s[-–—]\s)',
  unicode: true,
);
// "Amazon Music presents: dodie - Now": who presents the names.
final _presents = RegExp(
  r'^[^|:()]+\s(?:presents|przedstawia):\s+(?=\S.*\s[-–—]\s)',
  caseSensitive: false,
);
// ", Żywiec , 28.06.2025", "- Opole Festiwal, 23.06.1993", ", 10.07.2021, Jawor" at the end or before
// a bracket (2026-12-31): the place, up to three capitalised words, and full date of a concert.
final _concertTail = RegExp(
  r'\s*[,\-–—]\s*(?:(\p{Lu}[\p{L}.]*(?:[ -]\p{Lu}[\p{L}.]*){0,2})\s*,?\s*'
  r'\d{1,2}[./-]\d{1,2}[./-]((?:19|20)\d{2})'
  r'|\d{1,2}[./-]\d{1,2}[./-]((?:19|20)\d{2})\s*,?\s*'
  r'(\p{Lu}[\p{L}.]*(?:[ -]\p{Lu}[\p{L}.]*){0,2}))\s*\)?\s*(?=$|[(\[])',
  unicode: true,
);
// "01 Czajnik" (2026-12-27): one without the dot, told by its zero — "99 Luftballons" and "007"
// stay, as do the band 04 Limited Sazabys and the series "07 zgłoś się".
final _zeroTrackNumber = RegExp(
  r'^(?!04 Limited|07 [Zz]głoś)0[1-9]\s+(?=\p{Lu})',
  unicode: true,
);
// "┃Cover by Raon Lee", "(Cover by X)", "- cover by X" at the end: who performs it. After a
// separator or in a bracket also "(guitar cover by X)" (2026-12-26) — "Air Guitar cover by X"
// keeps its title.
final _coverBy = RegExp(
  r'\s*(?:[|┃｜]|\s[-–—]\s)?\s*[(\[]?\s*'
  r'(?:(?<=[|┃｜(\[]\s*|\s[-–—]\s+)(?:(?:acoustic|electric|solo|fingerstyle)\s+)?'
  r'(?:guitar|bass|piano|violin|cello|ukulele|flute|harp|sax(?:ophone)?|organ|accordion|'
  r'kalimba|drums?)\s+)?'
  r'cover(?:ed)?\s+by\s+([^|┃｜()\[\]]+?)\s*[)\]]?\s*$',
  caseSensitive: false,
);
// "Ona tańczy dla mnie (jazz cover) by CeZik": a cover credit, then who performs it at the end
// (checked by `readCoverCredit`, so "Stand by Me (Live)" or "(Deep Cover) by X" stay).
final _byAfterCoverCredit = RegExp(
  r'(\s*[(\[][^()\[\]]*[)\]])\s+(by|\|)\s+([^|┃｜()\[\]]+?)\s*$',
  caseSensitive: false,
);
// "【Rainych】 Blinding Lights - The Weeknd | Japanese version (cover)": a name in the leading
// bracket, the names, "(cover)" at the end.
final _bracketedPerformer = RegExp(
  r'^\s*[\[【［]([^\[\]【】［］]+)[\]】］]\s*([^|┃｜]*[^|┃｜\s])(?:\s*[|┃｜].*?)?'
  r'\s*[(\[（]\s*cover\s*[)\]）]\s*$',
  caseSensitive: false,
);

/// Whether [name] is the [channel]'s name or its first words ("Rainych" of "Rainych Ran").
bool _startsChannelName(String name, String channel) {
  final key = normalizeForSearch(name);
  return _lettersKey(name).length >= 4 &&
      '${normalizeForSearch(_cleanChannel(channel))} '.startsWith('$key ');
}

/// "Plastic Love - Mariya Takeuchi (Cover) | Millie Snow" (2026-12-26): whether [name], after a
/// pipe behind a cover credit, is who performs it — when [names] are a title and then the
/// original's artist, one music.db knows; "Performer - Title (Cover) | Sofar London" has its
/// performer in front. Never junk, a version, or more than four words.
bool _namesPerformerAfterCover(
  String names,
  String name,
  String? Function(String name) artistNamed,
) {
  final split = _splitSpaced(names);
  return split != null &&
      _artistAfterTitle(split.$1, split.$2, artistNamed) != null &&
      name.split(_spaces).length <= 4 &&
      !_junkOnlyWords.hasMatch(name) &&
      !_junkSuffixWords.hasMatch(name) &&
      !_versionMarker.hasMatch(name) &&
      versionKindOf(name) == null;
}

// A channel that is a label's: "White House Records".
final _labelChannel = RegExp(
  r'\b(?:records|recordings|label|nagrania|music|productions?|entertainment)$',
  caseSensitive: false,
);
// Players credited after the title: ", gitara Paweł Smakulski".
final _playerCredit = RegExp(
  r'\s*,\s*(?:gitar[ay]|bas|perkusja|klawisze|skrzypce|saksofon|trąbka|cuty|scratche?|'
  r'wokal|chórki|realizacja|mix|mastering)\b.*$',
  caseSensitive: false,
);
// A guest at the end: "Brzmienie gość Sarsa", "Przerywamy program - feat. O.S.T.R. & Hades",
// "LOST w/ Polaroid Papi" (2026-12-26; not "w/ lyrics").
final _guestCredit = RegExp(
  r'(?:\s+gość\s+|\s+[-–—]\s+(?:feat\.?|ft\.?|featuring)\s+'
  r'|\s+w/\s*(?!(?:\S+\s+)?(?:lyrics?|subs?|subtitles|video|audio|chords|tabs?)\b))(.+)$',
  caseSensitive: false,
);
bool _isJunkBracket(String bracket) =>
    (_junkAnywhere.hasMatch(bracket) ||
        _website.hasMatch(bracket.trim()) ||
        _studioVersion.hasMatch(bracket.trim())) &&
    !_namesVersion(bracket);

// "Kaloryfer [www.dobrzewiesz.net]": the uploader's site.
final _website = RegExp(r'^(?:https?://|www\.)\S+$', caseSensitive: false);

// "Money - Pink Floyd HD (Studio Version)": the studio recording is the song itself, never
// another version of it.
final _studioVersion = RegExp(
  r'^(?:original\s+)?studio\s+(?:version|recording)$',
  caseSensitive: false,
);

// "Такі Молоді /Official Music Video/": junk between slashes instead of a bracket's.
final _slashWrapped = RegExp(r'(?<=\s)/([^/()\[\]]+)/(?=\s|$)');

/// [title] with a part between slashes ([_slashWrapped]) that [isJunk] says is junk written
/// as a bracket, for the bracket rules to cut; slashes between titles ("A / B") stay.
String _slashedJunkAsBracket(String title, bool Function(String) isJunk) =>
    title.replaceAllMapped(
      _slashWrapped,
      (m) => isJunk(m.group(1)!) ? '(${m.group(1)!.trim()})' : m.group(0)!,
    );

/// [title] without its junk brackets ([_junkAnywhere], not a version's) and the credits listed
/// after one ([_creditsAfterJunk]); the brackets become spaces.
String _withoutJunkBrackets(String title) {
  title = _slashedJunkAsBracket(title, _isJunkBracket);
  if (_creditsAfterJunk.firstMatch(title) case final credits?
      when credits.start > 0 && _isJunkBracket(credits.group(1)!)) {
    title = title.substring(0, credits.start);
  }
  if (_wordAfterJunk.firstMatch(title) case final word?
      when _isJunkBracket(word.group(1)!)) {
    title = title.substring(0, word.start);
  }
  if (_namesAfterJunk.firstMatch(title) case final again?
      when _isJunkBracket(again.group(1)!) &&
          _splitSpaced(title.substring(0, again.start)) != null &&
          !_latinLetter.hasMatch(again.group(2)!) &&
          !hasNonLatinLetters(title.substring(0, again.start))) {
    title = title.substring(0, again.start);
  }
  return title.replaceAllMapped(_anyBracket, (m) {
    final inside = m.group(1)!;
    bool isJunk(String part) =>
        _isJunkBracket(part) ||
        part.replaceAll(_junkOnlyWords, '').trim().isEmpty;
    final parts = inside.split(_slash);
    final junk = _isJunkBracket(inside);
    if (!junk && !parts.any(isJunk)) return m.group(0)!;
    // "(Planitb Acoustica Mix / 2014 Remastered)" (playlist "Ну пиздець!", 2026-12-18): a
    // version beside the release's junk keeps its bracket — without the version the request
    // named the original song. So does "(Hansa Session / Audio)" (2026-12-31).
    final versions = [
      for (final part in parts)
        if (versionKindOf(part) != null && !isJunk(part)) part.trim(),
    ];
    return versions.isNotEmpty
        ? ' (${versions.join(' / ')}) '
        : junk
        ? ' '
        : m.group(0)!;
  });
}

final _slash = RegExp(r'\s*/\s*');

// "*CD Quality*", "*HQ*": the upload's quality between asterisks, anywhere in the title.
final _starredQuality = RegExp(
  r'\*[^*]*\b(?:quality|hq|hd|\d{3,4}p)\b[^*]*\*',
  caseSensitive: false,
);
// An uploader's note at a title's end: "Losing Time / Grande Finale + Lyrics", "(+podkład)", the
// pitch it was retuned to ("Bezpowrotnie 432 Hz"), "ORIGINAL VERSION", "Incl. Lyrics", an Indian
// label's "Video Song", the record's size ('Stop Bajon 12"'), a browser tab's "- YouTube" (or with its dash lost to spaces), the
// file's codec with all after it ("- 1961 - H264 - Bibloteka").
final _uploadNote = RegExp(
  r'(?:\s*[(\[]?\+\s*(?:lyrics?|tekst(?:em)?|podkład(?:em)?)\.?[)\]]?|(?<=\S)\s+432\s*hz'
  r'|(?<=\S)\s+ori?ginal\s+version|(?<=\S)(?:\s+[-–—]\s+|\s{3,})youtube'
  r'|(?<=^[^"“”„«»]*\S)\s+(?:7|12)["”″]'
  r'|(?<=\S)\s+incl(?:\.|uding)?\s+lyrics|(?<=\S)\s+(?:full\s+)?video\s+song'
  r'|(?<=\S)(?:\s+[-–—]\s+(?:19|20)\d{2})?\s+[-–—]\s+[hx]\.?26[45]\b.*)\s*$',
  caseSensitive: false,
);
// "ROSA WALTON x HALLIE COGGINS - I REALLY WANT TO STAY AT YOUR HOUSE AMV CYBERPUNK
// EDGERUNNERS" (2026-12-26): a fan's anime video and its anime, after "Artist - Title".
final _amvNote = RegExp(r'(?<=\s[-–—]\s+\S.*)\s+AMV(?:\s[^-–—|]*)?$');
// "Stay With Me HD (Club Mix)" (2026-12-26): the quality in capitals before a bracket.
final _qualityBeforeBracket = RegExp(
  r"(?<=[\p{L}\p{N}!?.'’])\s+(?:HD|HQ)(?=\s*[(\[])",
  unicode: true,
);
// "Dead end Justice STRANGER THINGS [S2-E7] OST" (2026-12-26): the show in capitals and its
// episode after a title that isn't in capitals.
final _episodeNote = RegExp(
  r"(?<=\p{Ll}['’!?.)]*)(?:\s+[\p{Lu}\p{N}][\p{Lu}\p{N}'’&:.-]+)+"
  r'\s*[(\[]S\d{1,2}[\s-]*E\d{1,2}[)\]](?:\s+OST)?\s*$',
  unicode: true,
);
// "OH MY DAYUM ft. @Daym Drops": a guest named by a channel's handle; "(Live @ Odra)" stays.
final _handleMark = RegExp(
  r'(?<=\b(?:ft|feat|featuring)\b\.?\s+)@(?=\p{L})',
  caseSensitive: false,
  unicode: true,
);
// "@VIZEofficial  x Alan Walker – Space Melody" (2026-12-27): a channel's handle as a name of
// the credit before the dash; "@SPAMSODA" alone is a title.
final _creditedHandle = RegExp(
  r'(?<=^|\s[x&+]\s+|,\s+)@([\p{L}\p{N}_.]+)(?=.*\s[-–—]\s)',
  unicode: true,
);
// "Czerwone Gitary   Anna Maria   YouTube": the dashes a re-upload's file name lost; read as
// such only after an artist music.db knows.
final _lostDash = RegExp(r'(?<=[^\s\-–—|:/])\s{3,}(?=[^\s\-–—|:/])');
final _spacedDashAnywhere = RegExp(r'\s[-–—]\s');

/// [title] without the upload junk no bracket holds: the quality between asterisks ("Bullets -
/// Archive (Controlling Crowds) *CD Quality*"), an uploader's trailing note ([_uploadNote]) and
/// an uploaded file's extension at the end ("Isjunk Sviesa - Geriam Degtine.mov" — [_mediaExtension], also when a
/// junk bracket came after it); [title] itself when nothing would be left.
String _withoutUploadJunk(String title) => _orIfEmpty(
  title
      .replaceAll(_starredQuality, ' ')
      .replaceAll(_handleMark, '')
      .replaceAllMapped(_creditedHandle, (m) => _cleanChannel(m.group(1)!))
      .replaceAll(_qualityBeforeBracket, '')
      .replaceFirst(_uploadNote, '')
      .replaceFirst(_episodeNote, '')
      .replaceFirst(_amvNote, '')
      .replaceFirst(_mediaExtension, '')
      .replaceAll(_spaces, ' ')
      .trim(),
  title,
);

/// The artist music.db knows ([artistNamed]) that the right part of a "Title - Artist" upload
/// names, when the left part names none ("Since I've Been Lovin' You - Led Zeppelin HQ (with
/// lyrics)", "Bullets - Archive (Controlling Crowds)" — the bracket the album's name): the right
/// part without its trailing junk, else also without its trailing bracket. `null` otherwise —
/// also when the left part is a known artist too ("The Beatles - The Beatles - …"). MusicDatabase
/// only flags such a swap for review (`possible_swap_artist()`); the phone takes it at once.
String? _artistAfterTitle(
  String left,
  String right,
  String? Function(String name) artistNamed,
) {
  final main = withoutFeatCredits(left) ?? left;
  bool allKnown(List<String>? parts) =>
      parts != null && parts.every((part) => artistNamed(part) != null);
  // "Dua Lipa & BLACKPINK - Kiss and Make Up" (2026-12-26): a joined credit before the dash.
  if (artistNamed(left) != null ||
      artistNamed(main) != null ||
      allKnown(artistCreditParts(main))) {
    return null;
  }
  final name = stripTrailingJunkSuffix(_stripJunkTail(right));
  if (artistNamed(name) case final artist?) return artist;
  // "Tonight - Phoenix feat. Ezra Koenig": the artist with a guest, as written.
  if (withoutFeatCredits(name) case final main?
      when artistNamed(main) != null) {
    return _featSpelled(
      name.replaceAllMapped(_bracketedGuest, (m) => ' ${m[1]}'),
    );
  }
  // "Ach te baby - Rynkowski Ryszard": the surname first.
  if (name.split(_spaces) case [final surname, final first]) {
    if (artistNamed('$first $surname') case final artist?) return artist;
  }
  // "Held for Questioning - Farrell ''Rusty'' Draper": a nickname in quotes (playlist "ффф
  // (2020-02)", 2026-12-11).
  for (final reading in nicknameReadings(name)) {
    if (artistNamed(reading) case final artist?) return artist;
  }
  // "It Don't Mean a Thing - Duke Ellington with Ivie Anderson": a singer "with" the band.
  if (_withCredit.firstMatch(name) case final m?
      when artistNamed(m.group(1)!) != null) {
    return name;
  }
  // "Title - Sam Butera & The Witnesses": a joined credit is the artist as written when music.db
  // knows its every name, or one of two words or more — "Kiss and Make Up" isn't by Kiss.
  final bracket = _trailingBracket.firstMatch(name);
  final bare = bracket == null ? name : name.substring(0, bracket.start).trim();
  final parts = artistCreditParts(withoutFeatCredits(bare) ?? bare);
  if (allKnown(parts) ||
      (parts?.any((p) => p.contains(' ') && artistNamed(p) != null) ?? false)) {
    return name;
  }
  return bracket == null ? null : artistNamed(bare);
}

/// Whether the dash of [split] is inside a title: "Metropolis - Part I: …" on the channel of an
/// artist music.db knows (2026-12-31), the part before it naming no artist.
bool _dashedPart(
  (String, String)? split,
  String channel,
  String? Function(String name)? artistNamed,
) =>
    split != null &&
    artistNamed != null &&
    _numberedPart.hasMatch(split.$2) &&
    !_namesChannel(split.$1, channel) &&
    !_namesKnownArtist(split.$1, artistNamed) &&
    artistNamed(_cleanChannel(channel)) != null;

final _numberedPart = RegExp(
  r'^(?:part|pt\.?|act|cz\.|część)\s*(?:\d+|[ivx]+)\b',
  caseSensitive: false,
);

/// [part] split at its last spaced dash when what follows names a version ([versionKindOf],
/// not only a release): "Martin Miller & Kirk Fletcher - Live in Studio" is the performer and
/// "Live in Studio"; `null` otherwise.
(String, String)? _trailingVersionPart(String part) {
  final dashes = [
    for (final m in RegExp(r'\s[-–—]\s').allMatches(part))
      if (_depthAt(part, m.start) == 0) m,
  ];
  if (dashes.isEmpty) return null;
  final rest = part.substring(0, dashes.last.start).trim();
  final version = part.substring(dashes.last.end).trim();
  if (rest.isEmpty ||
      versionKindOf(version) == null ||
      namesRelease(version) ||
      _junkAnywhere.hasMatch(version)) {
    return null;
  }
  return (rest, version);
}

final _bracketedGuest = RegExp(
  r'\s*[(\[]\s*((?:ft|feat|featuring)\b[^()\[\]]*?)\s*[)\]]',
  caseSensitive: false,
);
final _withCredit = RegExp(r'^(.+?)\s+with\s+\S', caseSensitive: false);

// "Walk off the Earth (Lady Gaga Cover) Ft. Roomie": the performer, the covered artist, a guest.
final _performerOfCover = RegExp(
  r'^(.+?)\s*[(\[]\s*([^()\[\]]+?)\s+cover\s*[)\]]\s*(?:(?:feat|ft|featuring)\.?\s+(.+))?$',
  caseSensitive: false,
);

/// "The Edge of Glory - Walk off the Earth (Lady Gaga Cover) Ft. Roomie" by Walk off the Earth:
/// a "Title - Performer (Original Cover)[ ft. Guest]" upload, read as the performer's cover
/// ("The Edge of Glory (Lady Gaga cover)", artist "Walk off the Earth feat. Roomie") when the
/// performer is the channel or an artist music.db knows and the title isn't one. `null` otherwise.
({String performer, String cover})? _swappedCover(
  String left,
  String right,
  String channel,
  String? Function(String name) artistNamed,
) {
  final m = _performerOfCover.firstMatch(right.trim());
  if (m == null || artistNamed(left) != null) return null;
  final name = m.group(1)!.trim();
  final key = normalizeForSearch(name).replaceAll(' ', '');
  final channelKey = normalizeForSearch(_cleanChannel(channel))
      .replaceAll(' ', '');
  final known = artistNamed(name);
  if (key.isEmpty || (known == null && key != channelKey)) return null;
  final original = m.group(2)!.trim();
  final guest = m.group(3)?.trim();
  final performer = known ?? name;
  return (
    performer: guest == null || guest.isEmpty
        ? performer
        : '$performer feat. $guest',
    cover: '$left (${artistNamed(original) ?? original} cover)',
  );
}

final _nickname = RegExp(
  r'''^(\S.*?)\s+(?:''|["“„'‘])([^"“”'‘’]+)(?:''|["”'’])\s+(\S.*)$''',
);

/// Names [name] stands for when it holds a nickname in quotes ("Farrell ''Rusty'' Draper"):
/// without the nickname ("Farrell Draper") and the nickname for the first name ("Rusty
/// Draper"); none without one.
List<String> nicknameReadings(String name) {
  final m = _nickname.firstMatch(name.trim());
  if (m == null) return const [];
  final last = m.group(3)!.trim();
  return ['${m.group(1)!.trim()} $last', '${m.group(2)!.trim()} $last'];
}

/// A playlist track's stored [title] cleaned as [parseYouTubeTrack] now cleans a video's, for
/// what is asked of MusicDatabase ([SongRequest.of]): a track imported before a fix to the
/// parser keeps its title until the next import ("ゆらゆら（Official Music Video）" from before
/// full-width brackets were read, "Đurđevdan - (Audio 1994)", "Bosanac -"), and the request
/// shouldn't ask for the junk. Only the junk brackets, the credits after one and the junk at the
/// end ([_stripJunkTail], by [artist]) go; [title] itself when nothing would be left.
String requestTitleOfVideo(String title, [String artist = '']) {
  final cut = _stripJunkTail(
    _withoutUploadJunk(_withoutJunkBrackets(withoutEmoji(title)))
        .replaceAll(_spaces, ' '),
    artist,
  );
  return cut.isEmpty ? title : cut;
}

// "Bregovic -Byłam Różą": one to three capitalised words, a dash glued to what follows.
final _gluedCollaborator = RegExp(
  r"^(\p{Lu}[\p{L}.'’]*(?:\s+\p{Lu}[\p{L}.'’]*){0,2})\s+[-–—](?=\p{Lu})(.+)$",
  unicode: true,
);

/// A collaborator's name glued before the title with a dash ("Bregovic -Byłam Różą" in "Kayah -
/// Bregovic -Byłam Różą", the song of Kayah and Goran Bregović): the name and the title, or `null`
/// for any other title — also when what follows the dash is a version's marker or upload junk
/// ("Song -Remix", "Song -Official"), which isn't a title of its own.
({String guest, String title})? gluedCollaborator(String title) {
  final m = _gluedCollaborator.firstMatch(title.trim());
  if (m == null) return null;
  final guest = m.group(1)!.trim();
  final rest = m.group(2)!.trim();
  if (normalizeForSearch(rest).replaceAll(' ', '').length < 2 ||
      versionKindOf(rest) != null ||
      namesRelease(rest) ||
      normalizeForSearch(rest.replaceAll(_junkOnlyWords, ' ')).isEmpty) {
    return null;
  }
  return (guest: guest, title: rest);
}

/// [text] without emoji and pictographic symbols ("Dzieci Burzy z Salki ⚡🌩️", "Apokalipsa 🔥"),
/// and block-letter art ("█▬█ █ ▀█▀ … █▬█ █ ▀█▀"; Unicode's block elements and "▬" only, so the
/// "┃" read as a pipe stays), with the variation selectors, skin tones and joiners that belong
/// to them; letters of any
/// script and ordinary punctuation stay — "©", "®", "™", "‼", "⁉" and arrows too, which
/// Unicode also counts as pictographic. A joiner (U+200D) goes only between two pictographs:
/// some scripts need it between letters.
String withoutEmoji(String text) {
  if (!_emoji.hasMatch(text)) return text;
  return text
      .replaceAll(_emoji, ' ')
      .replaceAll(_spaces, ' ')
      // "(Remix 🔥)", "(🔥)": the brackets the emoji leaves behind.
      .replaceAllMapped(_spaceInBracket, (m) => m.group(1) ?? '')
      .replaceAll(_emptyBracket, '')
      .trim();
}

/// [text] without a description set between emoji at its end: '"NUR weißt DU nichts DAVON" -
/// Held 🎵 Gothic Hip Hop 🎶' by Jorgenson (playlist "Pidvallia", 2026-12-20) is Held's song,
/// "Gothic Hip Hop" the series it belongs to — [withoutEmoji] alone left "Held Gothic Hip Hop"
/// as the artist. Only with words before it, and never a version's marker ("🔥 Remix 🔥"). After
/// nothing but the channel's own name it is the song: "Yung Lean ♦ Ginseng Strip 2002 ♦".
String _withoutEmojiWrappedTail(String text, String channel) {
  final emoji = _emoji.allMatches(text).toList();
  if (emoji.length < 2) return text;
  final last = emoji.last;
  if (text.substring(last.end).trim().isNotEmpty) return text;
  // The emoji right before the description, past any run of emoji at the end.
  for (var i = emoji.length - 2; i >= 0; i--) {
    final between = text.substring(emoji[i].end, emoji[i + 1].start);
    if (between.trim().isEmpty) continue;
    final before = text.substring(0, emoji[i].start);
    if (normalizeForSearch(withoutEmoji(before)).isEmpty ||
        normalizeForSearch(between).isEmpty ||
        _versionMarker.hasMatch(between)) {
      return text;
    }
    // "🔊8D AUDIO🔊"
    if (_namesVersion(between)) {
      return '${before.trimRight()} (${between.trim()})';
    }
    return normalizeForSearch(before) ==
            normalizeForSearch(_cleanChannel(channel))
        ? '${before.trim()} - ${between.trim()}'
        : before.trimRight();
  }
  return text;
}

String _orIfEmpty(String text, String fallback) =>
    text.isEmpty ? fallback : text;

const _pictograph =
    r'(?![©®™‼⁉\u{2194}-\u{2199}\u{21A9}\u{21AA}])\p{Extended_Pictographic}';
// Variation selectors, skin tones, a keycap's mark and a subdivision flag's tags.
const _emojiModifier =
    r'[\u{FE0E}\u{FE0F}\u{1F3FB}-\u{1F3FF}\u{20E3}\u{E0020}-\u{E007F}]';
final _emoji = RegExp(
  '(?:$_pictograph(?:$_emojiModifier|\u{200D}$_pictograph)*'
  r'|[#*0-9]\u{FE0F}?\u{20E3}' // a keycap, "1️⃣"
  r'|[\u{1F1E6}-\u{1F1FF}]{1,2}' // a flag's regional indicators
  r'|[\u{FE0E}\u{FE0F}]' // a selector left alone
  // Block-letter art: "█▬█ █ ▀█▀" ("HIT") around a title.
  r'|[\u{2580}-\u{259F}\u{25AC}]+)',
  unicode: true,
);
final _spaceInBracket = RegExp(r'([(\[【（［]) | (?=[)\]】）］])');
final _emptyBracket = RegExp(r'\s*[(\[【（［][)\]】）］]');

// "nipplepeople FRKA (Official video), Kire Mitrev, Slavica Maras": names listed after the junk
// bracket that ends the title proper are its credits (the songwriters), not part of it.
final _creditsAfterJunk = RegExp(
  r'\s*[(\[【（［]([^()\[\]【】（）［］]*)[)\]】）］]\s*,\s*[^()\[\]【】（）［］|]+$',
);
// "Czarne i białe ( official video ) nowość": the upload's word after its junk bracket.
final _wordAfterJunk = RegExp(
  r'\s*[(\[【（［]([^()\[\]【】（）［］]*)[)\]】）］]\s*(?:wideo|nowość)\s*$',
  caseSensitive: false,
  unicode: true,
);
// "Molchat Doma - Volny (Official Lyrics Video) молчат дома - волны" (2026-12-26): both names
// again in another alphabet after the junk bracket.
final _namesAfterJunk = RegExp(
  r'\s*[(\[【（［]([^()\[\]【】（）［］]*)[)\]】）］]\s*([^()\[\]【】（）［］|]+\s[-–—]\s[^()\[\]【】（）［］|]+)$',
);
// "General Woo U mom zivotu Official": the word alone at the end.
final _trailingOfficial = RegExp(r'(?<=\S)\s+official$', caseSensitive: false);
// "(Bob Dylan's 'Man Gave Names to All the Animals')": the song this one is a version of.
final _originalName = RegExp(
  '\\s*[(\\[][^()\\[\\]]+?[\'’]s\\s+[\'‘’"“”«][^()\\[\\]]+[\'‘’"“”»]\\s*[)\\]]\\s*\$',
);
final _latinLetter = RegExp(r'[A-Za-z]');

/// [song] without a trailing bracket that names it otherwise: the song it's a version of, or
/// the title in another alphabet after a Latin one ("SILHOUETTE (シルエット)").
String _withoutOriginalName(String song) {
  final named = _originalName.firstMatch(song);
  if (named != null && named.start > 0) {
    return song.substring(0, named.start).trim();
  }
  final bracket = _trailingBracket.firstMatch(song);
  if (bracket == null || bracket.start == 0) return song;
  final inside = bracket.group(1)!;
  final before = song.substring(0, bracket.start);
  if (hasNonLatinLetters(inside) &&
      !_latinLetter.hasMatch(inside) &&
      _latinLetter.hasMatch(before) &&
      !hasNonLatinLetters(before)) {
    return before.trim();
  }
  return song;
}

/// "The Cure | Talk Talk | Foghorn - muzyka na jesień": artists between pipes, the first one an
/// artist music.db knows and the last one followed by the title — as "A, B, C - title";
/// `null` for any other title.
String? _pipedArtists(String title, String? Function(String name) artistNamed) {
  final parts = title.split(_pipe).map((p) => p.trim()).toList();
  if (parts.length < 2 || parts.any((p) => p.isEmpty)) return null;
  final last = _splitSpaced(parts.last);
  if (last == null || artistNamed(parts.first) == null) return null;
  return '${[...parts.take(parts.length - 1), last.$1].join(', ')} - ${last.$2}';
}

/// "Daft Punk | Something About Us | Pomplamoose" by PomplamooseMusic (playlist "Pidvallia",
/// 2026-12-20, sent as the channel's "Daft Punk"): "`<original artist> | <title> | <performer>`",
/// the last part the channel's artist ([_channelArtist]) and the first one an artist music.db
/// knows ([artistNamed]) while the middle one isn't — the performer's cover, as "performer -
/// title (original cover)". `null` for any other title: "Les Yeux Noirs (Dark Eyes) | Django
/// Reinhardt | Pomplamoose" names the title first, and [_pipeSuffix] keeps it.
String? _coverBetweenPipes(
  String title,
  String channel,
  String? Function(String name) artistNamed,
) {
  if (_splitSpaced(title) != null) return null;
  final parts = title.split(_pipe).map((p) => p.trim()).toList();
  if (parts.length != 3 || parts.any((p) => p.isEmpty)) return null;
  String key(String name) =>
      normalizeForSearch(withoutFeatCredits(name) ?? name).replaceAll(' ', '');
  final channelArtist = _channelArtist(channel, title, artistNamed);
  final performer = key(channelArtist);
  // The channel's name may be one of the artist's synonyms ("PomplamooseMusic").
  final known = artistNamed(withoutFeatCredits(parts.last) ?? parts.last);
  if (performer.isEmpty ||
      (key(parts.last) != performer &&
          (known == null ||
              known !=
                  artistNamed(
                    withoutFeatCredits(channelArtist) ?? channelArtist,
                  )))) {
    return null;
  }
  final original = artistNamed(parts.first);
  if (original == null || artistNamed(parts[1]) != null) return null;
  return '${parts.last} - ${parts[1]} ($original cover)';
}

/// "Rihanna - Don't Stop The Music | Rolling Keys Cover" (2026-12-25) with the pipe part as a
/// credit in brackets, after a first artist music.db knows ([artistNamed]): "(Cover by Rolling
/// Keys)" for another known artist, which names a cover by either of the two and never the
/// original ("Halestorm - Bad Romance | Lady Gaga Cover" reads the same), else as it says,
/// "(Piano Cover)". `null` for any other title, and on the first artist's own channel, where
/// the pipe part names who is covered.
String? _pipedCover(
  String title,
  String channel,
  String? Function(String name) artistNamed,
) {
  final m = _coverAfterPipe.firstMatch(title);
  if (m == null) return null;
  final (song, name) = (m.group(1)!, m.group(2)!);
  final artist = artistNamed(_splitSpaced(song)?.$1 ?? '');
  if (artist == null ||
      artist == artistNamed(_channelArtist(channel, title, artistNamed)) ||
      readCoverCredit('x ($name cover)') == null) {
    return null;
  }
  final other = artistNamed(name);
  return other == null || other == artist
      ? '$song ($name Cover)'
      : '$song (Cover by $name)';
}

final _coverAfterPipe = RegExp(
  r'^([^|┃｜]+?)(?:\s+\|\s+|\s*[┃｜]\s*)([^|┃｜()\[\]]+?)\s+cover\s*(?:$|[|┃｜])',
  caseSensitive: false,
);

/// [title] with the part after its first pipe written as a bracket when that part names a
/// version ([versionKindOf]: "Rick & Morty - Evil Morty | Sad Piano Version" — playlist
/// "Pidvallia", 2026-12-20, sent as "Evil Morty", while music.db has "Evil Morty Sad Piano
/// Version"): another recording, not the channel's or the upload's words, which [_pipeSuffix]
/// cuts. A release's name ("| Radio Edit") or upload junk ("| Official Video") isn't one.
String _pipeVersionAsBracket(String title) {
  final first = _pipe.firstMatch(title);
  if (first == null || first.start == 0) return title;
  final rest = title.substring(first.end);
  final next = _pipe.firstMatch(rest);
  final part = (next == null ? rest : rest.substring(0, next.start)).trim();
  if (part.isEmpty ||
      part.split(_spaces).length > (_liveSomewhere.hasMatch(part) ? 10 : 5) ||
      versionKindOf(part) == null ||
      namesRelease(part) ||
      _junkAnywhere.hasMatch(part)) {
    return title;
  }
  return '${title.substring(0, first.start)} ($part)'
      '${next == null ? '' : rest.substring(next.start)}';
}

// "Live at Orange Room, Kyiv 2022" (2026-12-26): a venue's name takes more words than a marker.
final _liveSomewhere = RegExp(
  r'^live\s+(?:at|in|from)\s',
  caseSensitive: false,
);

// "• WOLNYM TEMPEM • Agnieszka Musiał • błogo": bullets between a title's parts, with spaces
// (or the title's start / end) around them — so Catalan's "l·l" is no separator.
final _bullet = RegExp(r'(?:^|\s+)[•·●∙⋅](?:\s+|$)');

/// "• WOLNYM TEMPEM • Agnieszka Musiał • błogo" by "Agnieszka Musiał" (playlist "ダウンロード",
/// 2026-12-16, asked for whole): parts between bullets, one of them the channel's name (else
/// the first one an artist music.db knows — [artistNamed]) — the artist, and the title the parts
/// before the artist (the part after it is the album, "Błogo") or, with the artist first, the
/// part right after it. `null` for any other title. `SongCatalog.findByName` reads a stored
/// title so with its artist as [channel].
({String artist, String title})? bulletedTitle(
  String title,
  String channel, [
  String? Function(String name)? artistNamed,
]) {
  if (!_bullet.hasMatch(title)) return null;
  final parts = [
    for (final part in title.split(_bullet))
      if (part.trim() case final p when p.isNotEmpty) p,
  ];
  if (parts.length < 2) return null;
  final name = normalizeForSearch(_cleanChannel(channel));
  var i = parts.indexWhere(
    (part) => name.isNotEmpty && normalizeForSearch(part) == name,
  );
  if (i < 0 && artistNamed != null) {
    i = parts.indexWhere((part) => artistNamed(part) != null);
  }
  if (i < 0) return null;
  // "Leo Sayer - When I Need You • TopPop" by TopPop (2026-12-24): the channel naming itself
  // after the whole "Artist - Title".
  if (i == 1 && parts.length == 2) {
    if (_splitSpaced(parts.first) case (final artist, final song)
        when artistNamed?.call(artist) != null) {
      return (artist: artist, title: song);
    }
  }
  return (artist: parts[i], title: i == 0 ? parts[1] : parts.take(i).join(' '));
}

// 'American Life "Director's Cut UNCENSORED Version"': a note in double quotes after the title.
final _trailingQuotedNote = RegExp(r'(?<=\S)\s+["“„«]([^"“”„«»]+)["“”»]\s*$');
// Which cut of the music video an upload is — never which recording.
final _videoCut = RegExp(
  r"\b(?:director['’]?s\s+cut|uncensored|censored)\b",
  caseSensitive: false,
);

/// 'Madonna | American Life "Director's Cut UNCENSORED Version"' by a fan's channel (playlist
/// "America (2018-12)", 2026-12-09, read as "Madonna" by the channel): two pipe parts and no
/// " - ", the left one an artist music.db knows ([artistNamed]) or the channel's ("STRFKR //
/// Isabella of Castile" by "STRFKR Music") — as "artist - title", the
/// title without a trailing note in quotes or a bracket that only says which upload or cut of
/// the video it is (a version's stays, as a bracket). Parts after them that are only junk go
/// first ("Robert Plant | 'Darkness Darkness' | Official Music Video", 2026-12-24). The artist
/// may follow a radio station's bracket ("GTA V Radio [Channel X] The Adolescents | Amoeba",
/// 2026-12-25). `null` for any other title, and when the right part is the channel's own name or
/// nothing but such junk.
String? _knownArtistPipe(
  String title,
  String channel,
  String? Function(String name) artistNamed,
) {
  if (_splitSpaced(title) != null) return null;
  final parts = title.split(_pipe).map((p) => p.trim()).toList();
  while (parts.length > 2 &&
      normalizeForSearch(parts.last.replaceAll(_junkOnlyWords, ' ')).isEmpty) {
    parts.removeLast();
  }
  if (parts.length != 2 || parts.any((p) => p.isEmpty)) return null;
  var artist = parts.first;
  if (artistNamed(artist) == null &&
      normalizeForSearch(artist) !=
          normalizeForSearch(_channelArtist(channel, title, artistNamed))) {
    final m = _artistAfterStation.firstMatch(artist);
    if (m == null || _isMatchingJunk(m[1]!) || versionKindOf(m[1]!) != null) {
      return null;
    }
    artist = m[2]!;
    if (artistNamed(artist) == null &&
        artistNamed(artist.replaceFirst(_leadingThe, '')) == null) {
      return null;
    }
  }
  var song = parts.last.replaceFirstMapped(_trailingQuotedNote, (m) {
    final note = m.group(1)!.trim();
    return _versionMarker.hasMatch(note) && !_videoCut.hasMatch(note)
        ? ' ($note)'
        : '';
  });
  song = _withoutJunkBrackets(song).replaceAllMapped(
    _anyBracket,
    (m) => _videoCut.hasMatch(m.group(1)!) ? ' ' : m.group(0)!,
  );
  song = _stripJunkTail(song.replaceAll(_spaces, ' ').trim());
  final name = normalizeForSearch(_cleanChannel(channel)).replaceAll(' ', '');
  if (normalizeForSearch(song.replaceAll(_junkOnlyWords, ' ')).isEmpty ||
      (name.isNotEmpty &&
          normalizeForSearch(song).replaceAll(' ', '') == name)) {
    return null;
  }
  return '$artist - $song';
}

// "GTA V Radio [Channel X] The Adolescents": where it was heard, then the artist.
final _artistAfterStation = RegExp(r'^[^\[\]]+\[([^\[\]]+)\]\s+([^\[\]]+)$');
final _leadingThe = RegExp(r'^the\s+', caseSensitive: false);

/// "If Minecraft was a Rhythm Game | Clean Bandit - Higher feat. iann dior" by DoodleChaos
/// (playlist of 2026-12-18): the uploader's own words first, the song as "Artist - Title" in a
/// later pipe part — that part, when its artist (without a "feat.") is one music.db knows
/// ([artistNamed]) and the first part splits at no dash, or names no artist music.db knows on
/// either side of it nor the channel's ("GTA: Vice City Stories - Wave 103 | Frankie Goes to
/// Hollywood - "Relax" (Poor quality)" — a game's radio station first, 2026-12-23; "Known Artist
/// - Song | Other Artist - X" stays the first one's). `null` for any other title.
String? _pipePartWithArtist(
  String title,
  String channel,
  String? Function(String name) artistNamed,
) {
  final parts = title.split(_pipe).map((p) => p.trim()).toList();
  if (parts.length < 2) return null;
  if (_splitSpaced(parts.first) case (final left, final right)) {
    // "Cyberpunk: Edgerunners — Ending Theme | Let You Down by Dawid Podsiadło | Netflix".
    if (_junkPhrases.contains(right.toLowerCase())) {
      if (titleByKnownArtist(parts[1], artistNamed) case final by?) {
        return '${by.artist} - ${by.title}';
      }
    }
    if (_namesKnownArtist(left, artistNamed) ||
        _artistAfterTitle(left, right, artistNamed) != null ||
        normalizeForSearch(left) ==
            normalizeForSearch(_channelArtist(channel, title, artistNamed))) {
      return null;
    }
  }
  for (final part in parts.skip(1)) {
    if (_splitSpaced(part) case (final artist, _)
        when artistNamed(withoutFeatCredits(artist) ?? artist) != null) {
      return part;
    }
  }
  return null;
}

/// Whether [credit] (without a "feat.") is an artist music.db knows ([artistNamed]), or a joined
/// credit naming one.
bool _namesKnownArtist(
  String credit,
  String? Function(String name) artistNamed,
) {
  final main = withoutFeatCredits(credit) ?? credit;
  return artistNamed(main) != null ||
      (artistCreditParts(main)?.any((part) => artistNamed(part) != null) ??
          false);
}

// "Official Soundtrack", "OST", "Official Music Video", once normalised — not "Score" or "Motion
// Picture Soundtrack", which are songs (Slyder's, Radiohead's).
final _genericTitle = RegExp(
  r'^(?:the )?(?:(?:(?:official|original|unofficial|full|complete) )*(?:soundtracks?|ost)'
  r'|(?:official |original )+(?:(?:motion picture|movie|film|game|video game|tv|anime) )?'
  r'(?:soundtracks?|score)'
  r'|(?:official |music |lyrics? )+(?:video|audio))$',
);

/// Whether [title] says only what an upload is ("Official Soundtrack"), so it names no song:
/// videos sharing it aren't one song ([requestNameKey]).
bool isGenericTitle(String title) =>
    _genericTitle.hasMatch(normalizeForSearch(title));

// "S01E01", "S02E04&08": the episode a song was in.
final _episode = RegExp(
  r'^S\d{1,2}\s?E\d{1,2}(?:[&+]E?\d{1,2})*(?!\w)\s*',
  caseSensitive: false,
);

/// "Rick and Morty Official Soundtrack | Don't Look Back - Kotomi & Ryan Elder | Rick and Morty"
/// (playlists of 2026-12-25, three videos all read as "Official Soundtrack"): a work's soundtrack
/// before the first pipe, the song's names after it — in two parts around a dash, else only the
/// title ([artist] `null`), when the work is an artist music.db knows ([artistNamed]) or the
/// channel's. An episode before the names goes, and what follows it is also
/// "`<title> | <artist>`" ("The Umbrella Academy Soundtrack | S01E01 | The Walker | FITZ AND THE
/// TANTRUMS |") or "`<title> by <artist>`" ("Sex Education SoundTrack | S02E04&08 I Can Change by Ezra Furman",
/// 2026-12-26). `null` for any other title.
({String work, String? artist, String title})? _songOfSoundtrackPipe(
  String title,
  String channel,
  String? Function(String name)? artistNamed,
) {
  final parts = title
      .split(_pipe)
      .map((p) => p.replaceFirst(_trailingPipe, '').trim())
      .toList();
  if (parts.length < 2 || !_compilationName.hasMatch(parts.first)) return null;
  var work = parts.first;
  if (_splitSpaced(work) case (final name, final rest)) {
    // "Time - Inception Soundtrack | Hans Zimmer" names the song before the pipe.
    if (!isGenericTitle(rest)) return null;
    work = '$name $rest';
  }
  if (isGenericTitle(work)) return null;
  bool known(String name) =>
      artistNamed != null && _namesKnownArtist(name, artistNamed);
  final afterEpisode = parts[1].replaceFirst(_episode, '');
  final hasEpisode = afterEpisode != parts[1];
  if (hasEpisode && afterEpisode.isEmpty) {
    parts.removeAt(1);
    if (parts.length < 2) return null;
  } else {
    parts[1] = afterEpisode;
  }
  final names = parts[1].replaceFirst(_leadingTrackNumber, '');
  if (_splitSpaced(names) case (final left, final right)) {
    if (versionKindOf(right) != null) {
      return (work: work, artist: null, title: '$left ($right)');
    }
    if (_isJunkOnly(right, left, channel)) {
      return (work: work, artist: null, title: left);
    }
    // These uploads name the song first ("Don't Look Back - Kotomi & Ryan Elder").
    return known(left)
        ? (work: work, artist: left, title: right)
        : (work: work, artist: right, title: left);
  }
  if (artistNamed != null) {
    // "S02E08 Skinhead Moonstomp by Symarip" and nothing more: the artist, however short.
    if (titleByKnownArtist(
          names,
          artistNamed,
          anyLength: hasEpisode && parts.length == 2,
        )
        case (:final artist, title: final song)) {
      return (work: work, artist: artist, title: song);
    }
  }
  final song = normalizeForSearch(names);
  final channelKey = normalizeForSearch(_cleanChannel(channel));
  if (hasEpisode && parts.length > 2 && song.isNotEmpty) {
    final next = parts[2];
    final nextKey = normalizeForSearch(next);
    if (nextKey.isNotEmpty &&
        nextKey != channelKey &&
        versionKindOf(next) == null &&
        normalizeForSearch(next.replaceAll(_junkOnlyWords, ' ')).isNotEmpty) {
      return known(names) && !known(next)
          ? (work: work, artist: names, title: next)
          : (work: work, artist: next, title: names);
    }
  }
  final bareWork = soundtrackArtistKey(work)
      ?.replaceFirst(RegExp(r' ost$'), '');
  final knownWork =
      bareWork != null &&
      ('$channelKey '.startsWith('$bareWork ') ||
          artistNamed?.call(bareWork) != null ||
          artistNamed?.call(work) != null);
  if (!knownWork ||
      song.isEmpty ||
      song == channelKey ||
      isGenericTitle(song) ||
      withoutFullReleaseMarker('x $names') != null ||
      normalizeForSearch(names.replaceAll(_junkOnlyWords, ' ')).isEmpty ||
      artistNamed?.call(names) != null) {
    return null;
  }
  return (work: work, artist: null, title: names);
}

/// The song of a work's soundtrack credited to the work ("Rick and Morty Official Soundtrack" —
/// "Don't Look Back"), as music.db often has it, for `SongCatalog.findByVideoTitle`: either side
/// of the dash as the title; empty for a title [_songOfSoundtrackPipe] doesn't read.
List<({String artist, String title})> soundtrackPipeReadings(
  String videoTitle,
  String channel,
  String? Function(String name) artistNamed,
) => switch (_songOfSoundtrackPipe(videoTitle, channel, artistNamed)) {
  (:final work, :final artist, :final title) => [
    for (final name in [title, ?artist]) (artist: work, title: name),
  ],
  null => const [],
};

final _spacedDot = RegExp(r'\s+\.\s+');

/// "PAŁON . Lavon Volski feat. Margarita Levchuk" (2026-12-23): two parts around the title's one
/// spaced dot, exactly one of them naming an artist music.db knows ([_namesKnownArtist]) — the
/// artist and the title; `null` otherwise.
(String, String)? _splitSpacedDot(
  String title,
  String? Function(String name)? artistNamed,
) {
  if (artistNamed == null) return null;
  final parts = title.split(_spacedDot).map((p) => p.trim()).toList();
  if (parts.length != 2 || parts.any((p) => p.isEmpty)) return null;
  final [left, right] = parts;
  final leftKnown = _namesKnownArtist(left, artistNamed);
  if (leftKnown == _namesKnownArtist(right, artistNamed)) return null;
  return leftKnown ? (left, right) : (right, left);
}

/// "Do As Infinity / Fukai Mori（Deep into the Forest）", "Labyrinth / MONDO GROSSO" on their
/// label's channel (2026-12-26): two parts around the title's one spaced slash, exactly one of
/// them an artist music.db knows ([artistNamed]) by the whole name — of two words and eight
/// letters or more, as a medley's part ("Dominion / Mother Russia") may be some artist's name
/// too, or of three Chinese, Japanese or Korean characters in a row, written without spaces
/// ("和楽器バンド / 千本桜", 2026-12-29); `null` otherwise. `SongCatalog.findByVideoTitle` tries it on every channel.
({String artist, String title})? slashReading(
  String title,
  String? Function(String name) artistNamed,
) {
  final at = _outsideBrackets(title, ' / ');
  if (at <= 0 || _outsideBrackets(title.substring(at + 3), ' / ') >= 0) {
    return null;
  }
  final left = title.substring(0, at).trim();
  final right = title.substring(at + 3).trim();
  final leftKnown = artistNamed(left) != null;
  if (right.isEmpty || leftKnown == (artistNamed(right) != null)) return null;
  final (artist, song) = leftKnown ? (left, right) : (right, left);
  return artist.contains(' ') && _lettersKey(artist).length >= 8 ||
          _cjkName.hasMatch(artist)
      ? (artist: artist, title: song)
      : null;
}

final _cjkName = RegExp(
  r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}ー]{3}',
  unicode: true,
);

/// [slashReading] on a channel that isn't an artist's music.db knows: "Beauty Queen / Horses" on
/// Tori Amos's is her medley, though there is a band Beauty Queen.
(String, String)? _splitSlashOnLabel(
  String title,
  String channel,
  String? Function(String name)? artistNamed,
) {
  if (artistNamed == null ||
      artistNamed(_channelArtist(channel, title, artistNamed)) != null) {
    return null;
  }
  return switch (slashReading(title, artistNamed)) {
    (:final artist, title: final song) => (artist, song),
    null => null,
  };
}

/// "Live It Up - Nicky Jam feat. Will Smith & Era Istrefi" on "NickyJamTV" (2026-12-26): whether
/// [credit], without its guests, is the [channel]'s name without its "TV" ([withoutTvSuffix]).
bool _namesTvChannel(String credit, String channel) {
  final name = withoutTvSuffix(_cleanChannel(channel));
  return name != null &&
      _lettersKey(name).isNotEmpty &&
      _lettersKey(withoutFeatCredits(credit) ?? credit) == _lettersKey(name);
}

final _unclosedQuote = RegExp(r'^\s*[„“]\s*(?=[^"“”„«»]+$)');

/// [title] without a last square bracket naming the label whose [channel] it is: "Later Bitches
/// [Ultra Music]" by Ultra Records (2026-12-26). Both must end in a label's word
/// ([_labelChannel]) and be alike before it.
String _withoutLabelBracket(String title, String channel) {
  final bracket = _trailingSquareBracket.firstMatch(title);
  if (bracket == null || bracket.start == 0) return title;
  String? label(String name) => _labelChannel.hasMatch(name)
      ? _lettersKey(name.replaceFirst(_labelChannel, ''))
      : null;
  final named = label(bracket.group(1)!.trim());
  return named == null || named.isEmpty || named != label(channel.trim())
      ? title
      : title.substring(0, bracket.start);
}

final _trailingSquareBracket = RegExp(r'\s*\[([^\[\]]+)\]\s*$');

// "Nina Simone-I Loves You Porgy": a dash with no space on either side.
final _tightDash = RegExp(r'(?<=\S)[-–—](?=\S)');
final _capitalized = RegExp(r'^\p{Lu}', unicode: true);
// "Spider-Man", "Half-Breed", "Hip-Hop": a hyphenated word's second half, never a title's start.
const _compoundEnds = {
  'man',
  'men',
  'woman',
  'women',
  'breed',
  'hop',
  'boy',
  'girl',
};

/// "Nina Simone-I Loves You Porgy" by "wigwambam", "The Supremes-You Keep Me Hangin' On" by
/// "iluvflorenceballard" (playlist "America (2018-12)", 2026-12-09, both sent as the channel's
/// song): "Artist-Title" with the dash glued on both sides, only when no other split applies.
/// Hyphenated words are why it is careful ("Jay-Z", "T-Rex", "Hip-Hop", "Half-Breed"): split at
/// a dash whose left part is an artist music.db knows ([artistNamed]), else at the title's only
/// such dash when the left part is two to four capitalised words, its last of at least four
/// letters, the right part at least two words starting with a capital and not a hyphenated
/// word's usual second half ([_compoundEnds]), and the channel neither named in the title nor
/// an artist music.db knows. `null` otherwise.
(String, String)? _splitTightDash(
  String title,
  String channel,
  String? Function(String name)? artistNamed,
) {
  final dashes = [
    for (final m in _tightDash.allMatches(title))
      if (_depthAt(title, m.start) == 0) m,
  ];
  if (dashes.isEmpty) return null;
  if (artistNamed != null) {
    for (final dash in dashes) {
      final left = title.substring(0, dash.start).trim();
      final right = title.substring(dash.end).trim();
      if (left.length > 1 && right.isNotEmpty && artistNamed(left) != null) {
        return (left, right);
      }
      // "Jura Stublić & Film-Srce na cesti": a joined credit of artists music.db all knows.
      final parts = artistCreditParts(left);
      if (right.isNotEmpty &&
          parts != null &&
          parts.every((part) => artistNamed(part) != null)) {
        return (left, right);
      }
    }
  }
  if (dashes.length != 1) return null;
  final left = title.substring(0, dashes.single.start).trim().split(_spaces);
  final right = title.substring(dashes.single.end).trim().split(_spaces);
  final name = normalizeForSearch(_cleanChannel(channel)).replaceAll(' ', '');
  if (left.length < 2 ||
      left.length > 4 ||
      !left.every(_capitalized.hasMatch) ||
      left.last.length < 4 ||
      right.length < 2 ||
      !_capitalized.hasMatch(right.first) ||
      _compoundEnds.contains(normalizeForSearch(right.first)) ||
      name.isEmpty ||
      normalizeForSearch(title).replaceAll(' ', '').contains(name) ||
      artistNamed?.call(channel) != null ||
      artistNamed?.call(_cleanChannel(channel)) != null) {
    return null;
  }
  return (left.join(' '), right.join(' '));
}

// "Strange Fruit Lyrics   Billie Holiday": the word between the names, not after them.
final _lyricsBetween = RegExp(
  r'^(.+?)\s+lyrics?\s+(.+)$',
  caseSensitive: false,
);

/// "Strange Fruit Lyrics   Billie Holiday" by "Bat Orkhon" (playlist "America (2018-12)",
/// 2026-12-09): "`<title> Lyrics <artist>`" — or the other way round — when exactly one side
/// is an artist music.db knows ([artistNamed]); `null` otherwise, and without [artistNamed].
(String, String)? _splitAroundLyrics(
  String title,
  String? Function(String name)? artistNamed,
) {
  if (artistNamed == null) return null;
  final m = _lyricsBetween.firstMatch(title);
  if (m == null) return null;
  final left = m.group(1)!.trim();
  final right = m.group(2)!.trim();
  final leftKnown = artistNamed(left) != null;
  final rightKnown = artistNamed(right) != null;
  if (leftKnown == rightKnown) return null;
  return rightKnown ? (right, left) : (left, right);
}

/// "White House Records & Fisz -- Na sznurowadle - KODEX": artist and title around " -- ",
/// the title up to its next " - " (a compilation's name after it); `null` without " -- ".
(String, String)? _splitDoubleDash(String title) {
  final at = _outsideBrackets(title, ' -- ');
  if (at <= 0) return null;
  final artist = title.substring(0, at).trim();
  var song = title.substring(at + 4).trim();
  final rest = _splitSpaced(song);
  if (rest != null) song = rest.$1;
  return artist.isEmpty || song.isEmpty ? null : (artist, song);
}

/// "Behind Blue Eyes - Limp Bizkit -- Tradução PT-BR e Clip." (2026-12-25): a title that already
/// reads "`<a> - <b>`" before its " -- ", without the note after it — one with a translation's or
/// an upload's word; `null` otherwise.
String? _withoutDoubleDashNote(String title) {
  final at = _outsideBrackets(title, ' -- ');
  if (at <= 0) return null;
  final left = title.substring(0, at).trim();
  final note = title.substring(at + 4);
  return _splitSpaced(left) != null &&
          (_junkOnlyWords.hasMatch(note) ||
              normalizeForSearch(note)
                  .split(' ')
                  .any(_lyricsMarkerWords.contains))
      ? left
      : null;
}

/// [artist] without a label's channel joined to it ("White House Records & Fisz" by White House
/// Records is Fisz): the label put its own name in front of the artist's.
String _withoutLabel(String artist, String channel) {
  final name = _cleanChannel(channel);
  if (!_labelChannel.hasMatch(name)) return artist;
  final key = normalizeForSearch(name);
  final parts = artistCreditParts(artist);
  if (parts == null) return artist;
  final rest = [
    for (final part in parts)
      if (normalizeForSearch(part) != key) part,
  ];
  return rest.isEmpty || rest.length == parts.length ? artist : rest.join(', ');
}

/// "Paramore: crushcrushcrush" by Paramore, "dylan.pl: Adam dał imiona zwierzętom" by
/// dylan.pl: "Artist: Title" when the part before the colon is the channel's name or an artist
/// music.db knows, or a work's soundtrack ([_soundtrackOfWork]: "Golden Sun Soundtrack: Isaac
/// Battle Theme" by an uploader — music.db credits such tracks to "`<work> OST`"); `null`
/// otherwise.
(String, String)? _splitColon(
  String title,
  String channel,
  String? Function(String name)? artistNamed,
) {
  final at = _outsideBrackets(title, ': ');
  if (at <= 0) return null;
  final artist = title.substring(0, at).trim();
  final song = title.substring(at + 2).trim();
  if (artist.isEmpty || song.isEmpty) return null;
  final name = normalizeForSearch(_cleanChannel(channel)).replaceAll(' ', '');
  if (name.isNotEmpty &&
      normalizeForSearch(artist).replaceAll(' ', '') == name) {
    return (artist, song);
  }
  if (_soundtrackOfWork.hasMatch(artist)) return (artist, song);
  return artistNamed?.call(artist) == null ? null : (artist, song);
}

// "Golden Sun Soundtrack", "CIVILIZATION III Conquests music" (playlist "Playlista dla Olejnika
// (2019-06)", 2026-12-09): a work's soundtrack, named by at least one word before the suffix.
final _soundtrackOfWork = RegExp(
  r'\S\s+(?:original\s+)?(?:soundtracks?|ost|o\.s\.t\.?|music|themes?)$',
  caseSensitive: false,
);

// Words of a part saying the upload has subtitles or sing-along lyrics: "English Sub &
// Singable Lyrics". Junk only when a whole part is made of them ("Lyrics of Love" is a title).
const _subtitleWords = {
  'english',
  'eng',
  'sub',
  'subs',
  'subbed',
  'subtitle',
  'subtitles',
  'subtitled',
  'singable',
  'romaji',
  'romanized',
  'kanji',
  'translation',
  'translations',
  'translated',
  'lyric',
  'lyrics',
  ..._subtitleJoiners,
};
// "with Lyrics", "w/ Lyrics", "w Lyrics" (playlist of 2026-12-25).
const _subtitleJoiners = {'and', 'with', 'w'};

/// [title] without a last " - " part made only of subtitle words ([_subtitleWords]) when what
/// is left still reads "`<a> - <b>`": "Chou - Amano Tsukiko - English Sub & Singable Lyrics"
/// (playlist "Playlista dla Olejnika (2019-06)", 2026-12-09) is "Chou - Amano Tsukiko", whose
/// sides music.db then tells apart. `null` when there's no such part.
String? _withoutSubtitlePart(String title) {
  final dashes = [
    for (final m in RegExp(r'\s[-–—]\s').allMatches(title))
      if (_depthAt(title, m.start) == 0) m,
  ];
  if (dashes.length < 2) return null;
  if (!_isSubtitleJunk(title.substring(dashes.last.end))) return null;
  return title.substring(0, dashes.last.start).trim();
}

// Languages a lyrics upload names after "Lyrics", normalised ([normalizeForSearch]).
const _lyricsLanguageWords = {
  'pl',
  'polskie',
  'polskimi',
  'po',
  'polsku',
  'english',
  'eng',
  'espanol',
  'spanish',
  'castellano',
  'polski',
  'polish',
  'francais',
  'french',
  'deutsch',
  'german',
  'italiano',
  'italian',
  'portugues',
  'portuguese',
  'russian',
  'japanese',
};

// Words that make such a run junk: without one of them, "… English" may be part of a name.
const _lyricsMarkerWords = {
  'lyric',
  'lyrics',
  'letra',
  'letras',
  'sub',
  'subs',
  'subtitles',
  'subtitulado',
  'subtitulada',
  'legendado',
  'legendada',
  'traduccion',
  'traducida',
  'traducao',
  'translation',
  'napisy',
  'napisami',
  'tlumaczenie',
};

/// [title] without a run of lyrics / subtitle words and languages run on at its end, with no
/// separator of its own: "When You're Gone - Akira Yamaoka & Mary Elizabeth McGlynn Lyrics
/// Español English" (a friend's link, 2026-12-17) is "When You're Gone - Akira Yamaoka & Mary
/// Elizabeth McGlynn", "Sabaton - The Hammer Has Fallen PL (polskie napisy)" (playlist
/// "Pidvallia", 2026-12-20) "Sabaton - The Hammer Has Fallen", "… with lyrics/subs" goes too.
/// A bracket is one piece of the run, whole or not at all — the cut never ends inside it (the
/// Sabaton upload was sent as "The Hammer Has Fallen PL (polskie"). After the last " - " only,
/// with words left before the run there; without a " - ", only a run holding a bracket ("Song
/// (napisy PL)"). The run needs a lyrics / subtitles word ([_lyricsMarkerWords]), not just a
/// language. `null` when there's no such run.
String? _withoutTrailingLyricsWords(String title) {
  final dashes = [
    for (final m in RegExp(r'\s[-–—]\s').allMatches(title))
      if (_depthAt(title, m.start) == 0) m,
  ];
  final start = dashes.isEmpty ? 0 : dashes.last.end;
  final pieces = [
    for (final m in _wordOrBracket.allMatches(title.substring(start))) m[0]!,
  ];
  var keep = pieces.length;
  var marked = false;
  var bracketed = false;
  while (keep > 1) {
    final piece = pieces[keep - 1];
    final words = normalizeForSearch(piece).split(' ')..remove('');
    if (words.isEmpty ||
        !words.every(
          (w) =>
              _lyricsMarkerWords.contains(w) ||
              _lyricsLanguageWords.contains(w) ||
              _subtitleWords.contains(w),
        )) {
      break;
    }
    if (words.any(_lyricsMarkerWords.contains)) marked = true;
    if (_anyBracket.hasMatch(piece)) bracketed = true;
    keep--;
  }
  if (!marked || keep == pieces.length || (dashes.isEmpty && !bracketed)) {
    return null;
  }
  return '${title.substring(0, start)}${pieces.take(keep).join(' ')}'.trim();
}

// A bracket whole, or a word outside one.
final _wordOrBracket = RegExp(r'[(\[【（［][^()\[\]【】（）［］]*[)\]】）］]|[^\s(\[【（［]+');

/// [text] is made only of [_subtitleWords], not only of [_subtitleJoiners].
bool _isSubtitleJunk(String text) {
  final words = normalizeForSearch(text).split(' ');
  return words.every(_subtitleWords.contains) &&
      !words.every(_subtitleJoiners.contains);
}

final _leadingSquareBracket = RegExp(
  r'^\s*[\[【［]([^\[\]【】［］]*)[\]】］]\s*(\S.*)$',
);

final _episodeBracket = RegExp(
  r'\s*[(\[]\s*ep(?:isode|\.)?\s*\d+\s*[)\]]',
  caseSensitive: false,
);

final _soundtrackBracket = RegExp(
  r'[(\[][^()\[\]]*\b(?:soundtrack|ost)\s*[)\]]\s*$',
  caseSensitive: false,
);

/// [title] without a leading square bracket naming the game, film or anime the song is from
/// ("[ Fatal Frame 2 ] Chou - Amano Tsukiko"), when the rest still reads "`<a> - <b>`" and the
/// bracket isn't an artist music.db knows ([artistNamed]) — a band named in brackets
/// ("[Alexandros] - …") has its dash right after it. `null` otherwise.
String? _withoutLeadingWork(
  String title,
  String? Function(String name)? artistNamed,
) {
  if (_splitSpaced(title) case (final work, final rest)
      when artistNamed != null && artistNamed(work) == null) {
    // "FIFA Football 2003 - Safri Duo - Played-A-Live [PC Soundtrack]": the game first.
    if (_splitSpaced(rest) case (final artist, _)
        when title.contains(_soundtrackBracket) &&
            artistNamed(artist) != null) {
      return rest;
    }
    // "Samurai Champloo - Same Ol' Thing (episode 26) - Force Of Nature" (2026-12-29): only with
    // the episode; "<someone> - <song> - <known artist>" may be someone's cover.
    if (_splitSpaced(rest, artistNamed) case (final song, final artist)
        when song.contains(_episodeBracket) && artistNamed(artist) != null) {
      return '$artist - ${song.replaceFirst(_episodeBracket, '')}';
    }
  }
  final m = _leadingSquareBracket.firstMatch(title);
  if (m == null) return null;
  final rest = m.group(2)!.trim();
  if (_splitSpaced(rest) == null ||
      normalizeForSearch(m.group(1)).isEmpty ||
      artistNamed?.call(m.group(1)!.trim()) != null) {
    return null;
  }
  return rest;
}

const _openingBrackets = '([【（［';
const _closingBrackets = ')]】）］';

/// Where [separator] first stands outside any bracket in [text], -1 when it doesn't.
int _outsideBrackets(String text, String separator) {
  var depth = 0;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (_openingBrackets.contains(c)) {
      depth++;
    } else if (_closingBrackets.contains(c)) {
      if (depth > 0) depth--;
    } else if (depth == 0 && text.startsWith(separator, i)) {
      return i;
    }
  }
  return -1;
}

/// How many brackets are open at [index] of [text].
int _depthAt(String text, int index) {
  var depth = 0;
  for (var i = 0; i < index; i++) {
    if (_openingBrackets.contains(text[i])) depth++;
    if (_closingBrackets.contains(text[i]) && depth > 0) depth--;
  }
  return depth;
}

// A producer's credit: "prod. Sergiusz", "(prod. by X)", "- prod. DJ Eprom", "produced by X";
// "prod" a whole word, so "Prodigy" stays.
final _bracketedProducer = RegExp(
  r'\s*[(\[]\s*(?:prod\b\.?|produced\s+by\b)[^()\[\]]*[)\]]',
  caseSensitive: false,
);
final _trailingProducer = RegExp(
  r'(?:\s+[-–—]\s+|\s*,\s*|\s+)(?:prod\b\.?|produced\s+by\b)\s*\S.*$',
  caseSensitive: false,
);

/// [title] without its producer's credits, bracketed anywhere (MusicDatabase's
/// `strip_producer_credit()`) or unbracketed at its end, with whatever follows ("Brzmienie,
/// prod. Sondr duet, gitara …" — unbracketed is the phone's own); a title that is nothing but
/// one stays.
String withoutProducerCredits(String title) {
  final cut = title
      .replaceAll(_bracketedProducer, ' ')
      .replaceFirst(_trailingProducer, '')
      .replaceAll(_spaces, ' ')
      .trim();
  return cut.isEmpty ? title : cut;
}

/// Phrases of [_junkPhrases] that only say which upload it is, not which edit: matching cuts
/// these, while "(Radio Edit)" or "(Original Mix)" still keep a title apart.
final _matchingJunkPhrases = {
  for (final phrase in _junkPhrases)
    if (!RegExp(r'\b(?:edit|mix|version|explicit)\b').hasMatch(phrase)) phrase,
  'original',
  // The song itself unless music.db has a row titled or marked so, which is tried first:
  // "Summertime Sadness (Radio Mix)", "Last Rhythm (Original Club Mix)" (2026-12-24).
  'radio mix',
  'original club mix',
};
// "(Explicit)", "(Explicit Version)", "(Clean Version)": the same recording, its words bleeped
// or not — "Enter The Ninja (Explicit Version)" is Die Antwoord's "Enter the Ninja".
final _explicitOrClean = RegExp(
  r'^(?:explicit(?:\s+version)?|clean\s+version)$',
  caseSensitive: false,
);
// "[LNT BLEND]": an uploader's blend of the song (playlist of 2026-12-18), for matching only —
// the request keeps it, and a plain title never names a version row ([readVersion]).
final _blend = RegExp(r'^(?:\S+\s+)?blend$', caseSensitive: false);
// "(Version II)", "(Video Version 2)": which music video, the same recording.
final _videoVersion = RegExp(
  r'^(?:video\s+|music\s+video\s+)?version\s+(?:[ivx]+|\d+)$',
  caseSensitive: false,
);
// Junk words a stored title may still end with, only cut for matching ("Bloom lyrics"):
// MusicDatabase never cuts a bare "lyrics" from a title, which a real one may end with.
final _matchingJunkSuffix = RegExp(
  r'\s*\b(?:(?:with\s+|w(?:/\s*|\s+))?lyrics|lyric|official|original|high\s+quality'
  r'|(?:remaster(?:ed)?\s+)?\d+th\s+anniversary\s+edition)\.?$',
  caseSensitive: false,
);
// "Sing For Absolution - Video": a junk word alone after a separator — never a bare "video",
// which a real title may end with ("Home Video").
final _dashedJunkWord = RegExp(
  r'\s+[-–—|:]\s*(?:video|audio|clip|lyrics?|teledysk|hd|hq)\.?$',
  caseSensitive: false,
);
// "[HD Upgrade]", "(1080p)": which upload, for matching only.
final _uploadQuality = RegExp(
  r'\b(?:hd|hq|upgrade|upgraded|\d{3,4}p)\b',
  caseSensitive: false,
);
// "MYRTLE {Official Music Video}": a curly bracket read as a round one.
final _curlyBracket = RegExp(r'\{([^{}]*)\}');
// "platt opus.wmv": an uploaded file's name (MusicDatabase's MEDIA_EXTENSION_RE), only at the
// very end and glued to a word, so "Mr. Blue Sky" or a lone ".mp3" stay.
final _mediaExtension = RegExp(
  r'(?<=\S)\.(?:mpg|mpeg|mp4|m4v|avi|wmv|flv|mkv|webm|mov|3gp|mp3|wav|flac|ogg|m4a|wma)\s*$',
  caseSensitive: false,
);
final _guestWord = RegExp(r'\s+gość\s+', caseSensitive: false);

/// The titles [title] (a playlist track's, as it was stored) may name a song by, in the order
/// to try them: itself, without [stripTrailingJunkSuffix]'s junk, and without whatever else
/// only describes the upload — junk brackets ([_junkAnywhere], [_junkPhrases] but the edits,
/// a year, "(Original)", "(Version II)", "[HD Upgrade]"; a doubled "((Videoclip))" and curly
/// "{Official Music Video}" too), a producer's credit ([withoutProducerCredits]), a file's
/// extension ("Courante.wmv" — MusicDatabase's `MEDIA_EXTENSION_RE`) and a trailing "lyrics" /
/// "official" ("Fast Car Lyrics.") or " - Video", a release year after a dash ("Kalashnjikov -
/// (audio) - 1995"), "(Full Ukrainian Version)" (the song in its own language) and block-letter
/// art ([withoutEmoji]). Version markers stay: "(Live)" still names only a live version. A
/// guest's "gość X" reads as "feat. X". Last, a title with a collaborator glued before it
/// ("Bregovic -Byłam Różą" — [gluedCollaborator]) is tried without the name. For matching only
/// (`SongCatalog.findByName`): the stored title isn't changed.
List<String> titlesToMatch(String title) {
  var clean = _orIfEmpty(withoutEmoji(title), title)
      .replaceAllMapped(_curlyBracket, (m) => '(${m.group(1)!})')
      .replaceAllMapped(_doubledBracket, (m) => '(${m.group(1)!})')
      .replaceAll(_guestWord, ' feat. ')
      .replaceFirst(_mediaExtension, '')
      .replaceAll(_starredQuality, ' ');
  clean = withoutProducerCredits(_slashedJunkAsBracket(clean, _isMatchingJunk))
      .replaceAllMapped(
        _anyBracket,
        (m) => m.start > 0 && _isMatchingJunk(m.group(1)!) ? ' ' : m.group(0)!,
      )
      .replaceAll(_spaces, ' ')
      .trim();
  while (true) {
    var next = stripTrailingJunkSuffix(clean);
    final cut = next
        .replaceFirst(_uploadNote, '')
        .replaceFirst(_episodeNote, '')
        .replaceFirst(_matchingJunkSuffix, '')
        .replaceFirst(_tvShow, '')
        .replaceFirst(_dashedJunkWord, '')
        .replaceFirst(_dashedYear, '')
        .replaceFirst(remasterSuffix, '')
        .replaceFirst(_yearAfterBracket, '')
        .trim()
        .replaceFirst(_leftoverSeparator, '')
        .trim();
    if (cut.isNotEmpty) next = cut;
    if (next == clean) break;
    clean = next;
  }
  return {
    title,
    stripTrailingJunkSuffix(title),
    if (clean.isNotEmpty) clean,
    if (gluedCollaborator(clean) case (:final title, guest: _)) title,
    ?_slashAsBracket(clean),
    ?_withoutTrailingLyricsWords(clean),
    ?withoutLatinGloss(clean),
    ?_beforeBackslash(clean),
    ?_leadingQuoted(clean),
    if (_leadingTrackNumber.hasMatch(clean))
      clean.replaceFirst(_leadingTrackNumber, ''),
    ?_withoutEdge(clean, _leadingYear),
    ?_withoutEdge(clean, _catalogNumber),
    if (_withoutEdge(clean, _albumTrack) case final track?
        when versionKindOf(track) == null)
      track,
    if (_partWord.hasMatch(clean))
      clean.replaceAllMapped(
        _partWord,
        (m) => m.group(1) == null ? 'Part ' : 'Pt. ',
      ),
  }.toList();
}

/// [title] without what [edge] matches at its start or end, `null` when it doesn't match or
/// nothing named would be left.
String? _withoutEdge(String title, RegExp edge) {
  final cut = title.replaceFirst(edge, '').trim();
  return cut == title || normalizeForSearch(cut).isEmpty ? null : cut;
}

// "Numero Uno - 1984 - Tora Tora Tora" (playlist "Nowa rzeczywistość", 2026-12-19): the release
// year before the title.
final _leadingYear = RegExp(r'^(?:19|20)\d{2}\s*[-–—]\s+(?=\S)');
// "Heavi Metal #06 - Furiat" (Fisz Emade, 2026-12-24): the album and the track's two-digit number
// before the title — not "Symphony #5 - …".
final _albumTrack = RegExp(r'^\S.*?\s#\d{2}\s+[-–—]\s+(?=\S)');
// "Oxygene, Pt. 4", "Oxygène (Part 4)": the word before a part's number, spelled either way.
final _partWord = RegExp(
  r'\b(?:(part)|pt)\b\.?\s*(?=(?:\d+|[ivx]+)\b)',
  caseSensitive: false,
);
// "Believe Zero056": a label's catalogue number after the title — letters, then three digits
// or more, glued.
final _catalogNumber = RegExp(r'(?<=\S)\s+[A-Za-z]{2,}\d{3,}$');

// "Beautiful World -2021 Remastered-", "Song - 2011 Remaster", "Song - Remastered 2009": a
// remaster named after a dash — which release, never another recording. MusicDatabase now cuts
// it from titles; music.db's copy on the phone may still hold such titles.
final remasterSuffix = RegExp(
  r'\s+[-–—]\s*(?:(?:19|20)\d{2}\s+)?(?:digital(?:ly)?\s+)?remaster(?:ed)?'
  r'(?:\s+(?:19|20)\d{2})?\s*[-–—]?\s*$',
  caseSensitive: false,
);

// "One Vision (Extended) 1985": the year after the title's last bracket.
final _yearAfterBracket = RegExp(r'(?<=[)\]])\s+(?:19|20)\d{2}$');
// "10-Nienawisć", "02 - Katatoniczna gorycz": a mixtape's track number glued before the title;
// "Disc 1 [06]  Etna Boogie", a disc's track in brackets.
final _leadingTrackNumber = RegExp(
  r'^(?:(?:disc|cd)\s*\d+\s+)?(?:[(\[]\d{1,3}(?:-\d{1,3})?[)\]]|\d{1,2}\s*[-–.])\s*(?=\p{L})',
  caseSensitive: false,
  unicode: true,
);
// "МУРЫ \\ Dzmitry Vaiciushkevich: Walls": the title, then its translation after backslashes.
final _backslashes = RegExp(r'\s+\\+\s+');
// "'Step Out' The Secret Life Of Walter Mitty Soundtrack": the song in quotes, then its film.
final _quotedStart = RegExp(
  r'''^(?:''|["“„'‘])([^"“”'‘’]+)(?:''|["”'’])\s+\S''',
);

/// [title]'s part before " \\ " (playlist "ффф (2020-02)", 2026-12-11: "МУРЫ \\ Dzmitry
/// Vaiciushkevich: Walls" is "Муры"); `null` without it.
String? _beforeBackslash(String title) {
  final m = _backslashes.firstMatch(title);
  if (m == null || m.start == 0) return null;
  return title.substring(0, m.start).trim();
}

/// The quoted part a [title] starts with, when more follows it; `null` otherwise.
String? _leadingQuoted(String title) =>
    _quotedStart.firstMatch(title)?.group(1)?.trim();

// "(2017 - Full EP Stream)", "[Full Album]", "- [ Full LP ]", "- FULL ALBUM [PART I]": the
// upload is a whole release.
final _fullReleaseMarker = RegExp(
  r'\s*(?:[-–—]\s*)?[(\[]?\s*(?:(?:19|20)\d{2}\s*[-–—]\s*)?full\s+(?:album|lp|ep)(?:/(?:lp|ep))?'
  r'(?:\s+stream)?\s*[)\]]?(?:\s*[(\[][^()\[\]]*[)\]])?\s*$',
  caseSensitive: false,
);

// "Kyojaku - Kokou no Gadan [Album]" (playlist "Nowa rzeczywistość", 2026-12-19): "album" alone
// in the last bracket.
final _bracketedAlbum = RegExp(
  r'\s*[(\[]\s*album\s*[)\]]\s*$',
  caseSensitive: false,
);

/// [title] without its marker of a whole release ("What's Paradise (Full Album)", "Gaijin 外人 -
/// [ Full LP ]", "Feng Suave EP (2017 - Full EP Stream)"), for a song music.db marks as a full
/// album (`songs.kind`); `null` without one.
String? withoutFullReleaseMarker(String title) {
  final m =
      _fullReleaseMarker.firstMatch(title) ?? _bracketedAlbum.firstMatch(title);
  if (m == null || m.start == 0) return null;
  final rest = title.substring(0, m.start).trim();
  return rest.isEmpty ? null : rest;
}

/// "Losing Time / Grande Finale" as "Losing Time (Grande Finale)": a part after one slash
/// (outside brackets) read as a subtitle, so [titleCoreKey]'s core of the part before it meets
/// music.db's "Losing Time (Grand Finale)". `null` for a title without exactly one such slash.
String? _slashAsBracket(String title) {
  final at = _outsideBrackets(title, ' / ');
  if (at <= 0 || _outsideBrackets(title.substring(at + 3), ' / ') >= 0) {
    return null;
  }
  final first = title.substring(0, at).trim();
  final second = title.substring(at + 3).trim();
  if (first.isEmpty || second.isEmpty || second.contains(RegExp(r'[()\[\]]'))) {
    return null;
  }
  return '$first ($second)';
}

bool _isMatchingJunk(String content) {
  // "[Full ver.]" as "[Full version]".
  final inside = content.trim().replaceFirst(_shortVersionEnd, ' version');
  if (_namesVersion(inside)) return false;
  return _junkAnywhere.hasMatch(inside) ||
      _releaseVersion.hasMatch(inside) ||
      namesRegionalRelease(inside) ||
      _studioVersion.hasMatch(inside) ||
      _junkSuffixWords.hasMatch(inside) ||
      _uploadQuality.hasMatch(inside) ||
      _matchingJunkPhrases.contains(inside.toLowerCase()) ||
      _explicitOrClean.hasMatch(inside) ||
      _blend.hasMatch(inside) ||
      _videoVersion.hasMatch(inside) ||
      _fullVersion.hasMatch(inside) ||
      _subtitlesOrShow.hasMatch(inside);
}

final _shortVersionEnd = RegExp(r'\s+ver\.?$', caseSensitive: false);

// "I Wanna Be Your Lover (Single Version)" (playlist "Nowa rzeczywistość", 2026-12-19): which
// release the recording is on — the song itself, for matching only. "(Radio Edit)" or "(Original
// Mix)" still keep a title apart. "(orginal version)" is a common misspelling. "(Director's Edit Version)" is the TV cut a soundtrack has
// ("The Cruel Angel's Thesis", playlist "Czornobajiwka", 2026-12-22).
final _releaseVersion = RegExp(
  r"^(?:(?:single|album|ori?ginal|lp|short(?:er)?)\s+version|director['’]?s\s+edit(?:\s+version)?)$",
  caseSensitive: false,
);

// "[Рус суб / Eng subs]", "(z serialu Rojst na Showmax)": the upload's subtitles, or the show
// the song was in (playlist "ффф (2020-02)", 2026-12-11).
final _subtitlesOrShow = RegExp(
  r'(?<!\p{L})(?:subs?|суб|субтитры)(?!\p{L})|^(?:z|ze)\s+(?:serialu|filmu|bajki)(?!\p{L})',
  caseSensitive: false,
  unicode: true,
);

// "(Full Ukrainian Version)", "(Full Version)": the whole song, in its own language — MusicDatabase
// finds Ruslana's "Дикі танці" by it; [readVersion] alone reads an `other` version.
final _fullVersion = RegExp(
  r'^full(?:\s+\p{L}+)?\s+version$',
  caseSensitive: false,
  unicode: true,
);

// "SKALINADA 1986", "Taniec Eleny 1997r": a release year at a title's end — MusicDatabase's
// `_TRAILING_YEAR` (`import_engine.py`); "1979" alone stays a title.
final _coreYear = RegExp(r'\s+(?:19|20)\d{2}(?:\s*r\.?)?\s*$');

/// [title]'s core, for the loosest match by name (`SongCatalog.findByName`, after every other
/// step): normalized without its brackets, trailing junk ([stripTrailingJunkSuffix]), a release
/// year at its end ("SKALINADA 1986" is Oliver Dragojević's "Skalinada"; not with [keepYear], for
/// music.db's own titles), a leading "The", "A" or "An" (when more is left) and the words standing for "&" — "The Foggy Dew" is "Foggy Dew",
/// "Sound & Color" "Sound And Color", "Ill Ray (The King)" "Ill Ray". A lite version of
/// MusicDatabase's `_title_core()` (`src/utils/discoveries/import_engine.py`), compared on both
/// sides as `find_song_loosely()` does. `null` when a bracket keeps the title apart from the bare
/// one: a version ([readVersion] — "(Live)" never names the studio song), a release that isn't
/// upload junk ("(Radio Edit)"), a cover credit or a full album. A word's dropped "g"
/// ([withDroppedG]: "Lovin'") counts as written out: "Since I've Been Lovin' You" is "Since I've
/// Been Loving You".
String? titleCoreKey(String title, {bool keepYear = false}) {
  if (readVersion(title) != null) return null;
  var keptApart = false;
  final bare = withDroppedG(title).replaceAllMapped(_anyBracket, (m) {
    final inside = m.group(1)!;
    if (versionKindOf(inside) != null ||
        (namesRelease(inside) && !_isMatchingJunk(inside)) ||
        readCoverCredit('x ${m.group(0)!}') != null ||
        _fullAlbum.hasMatch(inside)) {
      keptApart = true;
    }
    return ' ';
  });
  if (keptApart) return null;
  // "? (Fragezeichen)": nothing named outside the bracket — the bracket is the title.
  final named = normalizeForSearch(bare).isNotEmpty
      ? bare
      : withDroppedG(title).replaceAll(_bracketMarks, ' ');
  final junkless = stripTrailingJunkSuffix(named);
  final all = normalizeForSearch(
    keepYear
        ? junkless
        : _orIfEmpty(junkless.replaceFirst(_coreYear, ''), junkless),
  ).split(' ')..removeWhere((w) => w.isEmpty);
  final words = all.where((w) => !_ampersandWords.contains(w)).toList();
  if (words.isEmpty) words.addAll(all);
  if (words.length > 1 && const {'the', 'a', 'an'}.contains(words.first)) {
    words.removeAt(0);
  }
  return words.isEmpty ? null : words.join(' ');
}

/// The cores ([titleCoreKey]) a video's or a stored [title] may name a song by: with the year at
/// its end first, then without it. music.db's own titles keep theirs — "Blue Monday 1988" is
/// another recording than "Blue Monday" (2026-12-26), "Talerzyk 1992" than "Talerzyk 2000".
Set<String> titleCoreKeys(String title) => {
  ?titleCoreKey(title, keepYear: true),
  ?titleCoreKey(title),
};

/// The ways [title] may be a song's title with an upload's own words after it, as (the title
/// before, what follows): cut where a separator starts ("Hora Din Moldova - Moldova - Official
/// Music Video - Eurovision 2009", "-The Long Face -Icelandic Rock & Roll legends" — a leading
/// dash dropped first), at a bracket ("… (Episode One)"), a featured artist ("Momentary Bliss ft.
/// slowthai & Slaves") or a junk word ("Tubthumping Officiel official Soundtrack World Cup 98").
/// For `SongCatalog.findByName`'s title-prefix step, a lite version of MusicDatabase's
/// `LocalSongMatcher._title_prefix()`; the caller keeps versions apart.
List<(String, String)> titlePrefixReadings(String title) {
  final whole = title.trim().replaceFirst(_leadingDash, '').trim();
  final cuts = {
    for (final m in _prefixCut.allMatches(whole)) m.start,
    for (final m in _prefixJunkWord.allMatches(whole)) m.start,
  };
  return [
    for (final at in cuts.toList()..sort())
      if (whole.substring(0, at).trim() case final head when head.isNotEmpty)
        (head, whole.substring(at).trim()),
  ];
}

final _leadingDash = RegExp(r'^[-–—:|]+');
// " - ", " -Icelandic", " | ", " // ", ": ", "(", "[", " ft. ", " feat. ".
final _prefixCut = RegExp(
  r'\s+[-–—|]|\s+//\s|:\s|\s*[(\[【（［]|\s+(?:ft|feat|featuring)\.?\s',
  caseSensitive: false,
);
// "Tubthumping Officiel official …", "… music video": a word only an upload says.
final _prefixJunkWord = RegExp(
  r'\s+(?=(?:official|officiel|oficial|offizielles|video|videoclip|clip|'
  r'soundtrack|ost|lyrics?|audio|hd|hq|teledysk|music\s+video)\b)',
  caseSensitive: false,
);

/// [text] without a Latin transliteration in brackets after a name in another alphabet —
/// "Меч Арея (Mech Areya)" is "Меч Арея", "Тінь Сонця (Tin' Sontsya)" "Тінь Сонця" — else
/// `null`. Never a version's, a cover's or a junk bracket ("(Instrumental)" stays a version).
String? withoutLatinGloss(String text) {
  final m = _glossed.firstMatch(text.trim());
  if (m == null) return null;
  final name = m.group(1)!.trim();
  final gloss = m.group(2)!.trim();
  if (!_letter.hasMatch(name) ||
      _anyLatinLetter.hasMatch(name) ||
      !_latinOnly.hasMatch(gloss) ||
      _versionMarker.hasMatch(gloss) ||
      _isMatchingJunk(gloss) ||
      readVersion('x ($gloss)') != null) {
    return null;
  }
  return name;
}

final _glossed = RegExp(r'^(.*\S)\s*[(（]([^()（）]+)[)）]$');
final _letter = RegExp(r'\p{L}', unicode: true);
final _anyLatinLetter = RegExp(r'\p{Script=Latin}', unicode: true);
final _latinOnly = RegExp(
  r"^[\p{Script=Latin}][\p{Script=Latin}\s'’.\-]*$",
  unicode: true,
);

// "Lovin'", "Goin’": a word ending in "in" with its "g" left out, the apostrophe for it.
final _droppedG = RegExp(r"(?<=\p{L}in)['’](?!\p{L})", unicode: true);
// "'Berlin'", "‘Rock 'n' Roll’": a quote opened before a word — its closing one isn't a "g".
final _openingQuote = RegExp(r"(?:^|[\s(\[])['‘](?=\p{L})", unicode: true);

/// [title] with the "g" its words left out written back ("Lovin'" → "Loving"), for matching
/// keys only — never in a single-quoted title, whose closing quote may follow an "in"
/// ("'Berlin'").
String withDroppedG(String title) =>
    _openingQuote.hasMatch(title) ? title : title.replaceAll(_droppedG, 'g');

final _bracketMarks = RegExp(r'[()\[\]【】（）［］]');

// MusicDatabase's TITLE_AMPERSAND_WORDS: normalization drops the "&" itself.
const _ampersandWords = {'and', 'und', 'et', 'i', 'y', 'n'};
final _fullAlbum = RegExp(r'\bfull\s+album\b', caseSensitive: false);

// "LUVVER /// VIBES" too.
final _leadingSeparator = RegExp(r'^(?:[-–—:]|/{2,})\s+');
final _leadingBracket = RegExp(r'^[(\[【（［][^()\[\]【】（）［］]*[)\]】）］]\s*');

/// Artist and song of an event's video, "`<event with its year> | <artist> | <song>`", the last
/// part the channel's own name ("FRYDERYKI 2018 | Daria Zawiałow & Krzysztof Zalewski |
/// Malinowy chruśniak + Polsko | Gala Fryderyk"), where [_pipeSuffix] alone would leave only the
/// event. `null` for any other title: with a " - ", or not exactly those three parts. MusicDatabase's
/// `split_event_pipes()` (`src/utils/common/sanitize/text.py`) reads it the same way, but with no
/// channel to compare it drops any fourth part.
(String, String)? _splitEventPipes(String title, String channel) {
  if (_splitSpaced(title) != null) return null;
  final parts = title.split(_pipe).map((p) => p.trim()).toList();
  final name = normalizeForSearch(_cleanChannel(channel)).replaceAll(' ', '');
  if (parts.length == 4 &&
      name.isNotEmpty &&
      normalizeForSearch(parts.last).replaceAll(' ', '') == name) {
    parts.removeLast();
  }
  if (parts.length != 3 ||
      parts.any((p) => p.isEmpty) ||
      !_year.hasMatch(parts.first)) {
    return null;
  }
  return (parts[1], parts[2]);
}

// "#hot16challenge"; never a bare number, which is part of the name ("Funk #49", "Polish Edits
// #15" — playlist "ффф (2020-02)", 2026-12-11).
final _hashtag = RegExp(r'#(?=[^\s#]*\p{L})\S+', unicode: true);
// "#ElectroSwing || Jamie Berry - Peeping Tom" (2026-12-29): only hashtags before the names.
final _hashtagsBeforeNames = RegExp(r'^(?:#\S+\s+)+\|\s+(?=[^|]*\s[-–—]\s)');
final _spaces = RegExp(r'\s+');
// Full-width brackets too: "ゆらゆら（Official Music Video）" by YeYe.
final _anyBracket = RegExp(r'[\(\[【（［]([^()\[\]【】（）［］]*)[\)\]】）］]');
final _trailingBracket = RegExp(r'\s*[\(\[【（［]([^()\[\]【】（）［］]*)[\)\]】）］]\s*$');
final _doubleQuotes = RegExp(r'["“”„‟『』]');
final _quoted = RegExp(r"^(?:''|[‘’'«»])(.+?)(?:''|[‘’'«»])$");
final _gluedDash = RegExp(r'(?<=\S)[-–—]\s+');
final _dashBeforeTitle = RegExp(r'\s+[-–—](?=\S)');
// "Mínus -The Long Face -Icelandic Rock & Roll legends": the second one starts a description.
final _twoDashesBefore = RegExp(r'^\S[^-–—]*\s[-–—]\S[^-–—]*\s[-–—]\S');

/// A bracket with one of these words anywhere in the title is junk (MusicDatabase's
/// YOUTUBE_TITLE_JUNK_MARKER_WORDS_ANYWHERE; "mv" / "pv" / "directed by" the phone's own — "[PV]").
final _junkAnywhere = RegExp(
  r'\b(animation|official|lyrics|lyric|visualiser|visualizer|video|clip|officiel|'
  r'oryginał|odsłuch|subtitles|4k|remaster|remastered|oficial|unofficial|teledysk|tekst|mv|pv|amv|'
  r'musikvideo|directed by)\b',
  caseSensitive: false,
);

/// The trailing bracket is junk when its whole content is one of these
/// (YOUTUBE_TITLE_JUNK_PHRASES) …
const _junkPhrases = {
  'official video',
  'official audio',
  'official music video',
  'official lyric video',
  'lyric video',
  'lyrics',
  'hd',
  'hq',
  'link',
  'videoclip',
  'musicvideo',
  'video clip',
  'original radio edit',
  'radio edit',
  'radio version',
  'album version',
  'original mix',
  'explicit',
  'clean version',
  'edit',
  'full song',
  'full length',
  'high quality',
  'promo',
  'opening theme',
  'ending theme',
  'opening song',
  'ending song',
};

/// … or it contains one of these words, or a year (YOUTUBE_TITLE_JUNK_MARKER_WORDS).
final _junkSuffixWords = RegExp(
  r'\b(soundtrack|audio|from|video|\d{4})\b',
  caseSensitive: false,
);

/// A bracket naming a version of the song is never junk, whatever else it says: "(Live @ Odra,
/// Wrocław / ZORZA 2025)", "(Official Acoustic Live Video)" (VERSION_MARKER_RE).
final _versionMarker = RegExp(
  r'\b(live|cover|remix|acoustic|extended|club edit|unplugged|demo|instrumental|'
  r'outtakes?|roughs|rough mix(?:es)?|teaser|reaction)\b',
  caseSensitive: false,
);

/// Whether a bracket's [content] names a version, by [_versionMarker] or by [versionKindOf]
/// ("BBC 6Music Session - June 2009", "8D audio & rain sounds") — not by a bare "version", which may
/// be the upload's ("Video Version").
bool _namesVersion(String content) =>
    _versionMarker.hasMatch(content) ||
    !const {null, VersionKind.other}.contains(versionKindOf(content));

/// Phrases cut from the very end of a title, unbracketed: MusicDatabase's
/// `TITLE_JUNK_SUFFIXES` (`src/config/constants.py`).
const _titleJunkSuffixes = [
  'official music video',
  'official lyric video',
  'official video',
  'official audio',
  'music video',
  'lyric video',
  'video clip',
  'videoclip',
  'musicvideo',
  'dance performance video',
  'performance video',
  'm/v',
  'full song',
  // An anime's or a game's theme named by its place in the show: "Cowboy Bebop - The Real
  // Folk Blues ending theme".
  'opening theme',
  'ending theme',
  'opening song',
  'ending song',
  'oficjalny odsłuch',
  'oficjalny odsłuch albumu',
  // The phone's own (2026-12-25): 'happysad - "Zanim pójdę" - oficjalne video'.
  'oficjalne video',
  'oficjalne wideo',
  'oficjalny teledysk',
  'oficjalny klip',
  // "Life On Mars? HQ AUDIO", "Albert Promo" (2026-12-31).
  'hq audio',
  'hd audio',
  'remastered audio',
  'high quality',
  'promo',
  'hd',
  'hq',
  '4k',
];

// "Never Ending Song" (2026-12-29) is a whole title, not "Never" with an "ending song".
final _titleJunkSuffix = RegExp(
  '\\s*\\b(?!(?<=never[\\s-])ending\\b)(?:${_titleJunkSuffixes.map(RegExp.escape).join('|')})\\s*\$',
  caseSensitive: false,
);
final _leftoverSeparator = RegExp(r'\s*[-–—:|]+$');
// "Falling MV", "… PV": a music video's mark in capitals (K-pop, J-pop uploads), "Wszëtce Lëdze
// WIDEO", "… NOWOŚĆ" (2026-12-23) — only in capitals, after a word, so a title ending in a word
// "Mv" or "wideo" stays. The phone's own, not
// MusicDatabase's `TITLE_JUNK_SUFFIXES`.
final _upperCaseVideoWord = RegExp(r'(?<=\S)\s+(?:MV|PV|WIDEO|NOWOŚĆ)$');

/// [title] without the junk phrases stacked at its end ("Song Music Video Official Audio") and
/// the separator one leaves dangling ("Secret Youth - Music Video"); a title that is nothing but
/// such a phrase ("Ending Theme") stays — a port of MusicDatabase's
/// `strip_trailing_junk_suffix()` (`src/utils/common/sanitize/text.py`).
String stripTrailingJunkSuffix(String title) {
  var result = title.trim();
  while (true) {
    final cut = result
        .replaceFirst(_titleJunkSuffix, '')
        .replaceFirst(_upperCaseVideoWord, '')
        .trim();
    final left = cut.replaceFirst(_leftoverSeparator, '');
    if (cut == result || left.isEmpty) return result;
    result = left;
  }
}

// "(Top Of The Pops, 1977)", "(From Kiss eXposed)": where a take of its own was recorded.
final _tvShowName = RegExp(
  r'\b(?:top\s+of\s+the\s+pops|totp)\b',
  caseSensitive: false,
);

/// Whether a bracket's [content] names a take apart from the studio song (2026-12-25): a TV
/// show's, or one from a release or film named after [artist] ("From Kiss eXposed" by Kiss) — kept
/// in the title for MusicDatabase's owner to see, while [titlesToMatch] still cuts it. "(From
/// Shrek)", "(FIFA 12 Soundtrack)" only say where the song was used.
bool _namesOwnTake(String content, String artist) {
  if (_tvShowName.hasMatch(content)) return true;
  final name = normalizeForSearch(withoutFeatCredits(artist) ?? artist);
  final words = '${normalizeForSearch(content)} ';
  return name.isNotEmpty &&
      (words.startsWith('from $name ') || words.startsWith('from the $name '));
}

String _stripJunkSuffix(String title, String artist) {
  var result = title.trim();
  while (true) {
    final match = _trailingBracket.firstMatch(result);
    if (match == null) return result;
    final content = match.group(1)!.trim();
    if (_versionMarker.hasMatch(content) ||
        _namesOwnTake(content, artist) ||
        (!_junkPhrases.contains(content.toLowerCase()) &&
            (!_junkSuffixWords.hasMatch(content) || _namesVersion(content)))) {
      return result;
    }
    result = result.substring(0, match.start).trim();
  }
}

// "Kalashnjikov - (audio) - 1995": a release year after a dash.
final _dashedYear = RegExp(r'\s+[-–—]\s*(?:19|20)\d{2}$');
// "I Got You Babe - Sonny and Cher Top of the Pops 1965" (playlist "America (2018-12)",
// 2026-12-09): the TV show the upload was recorded from, with its year — not part of the names.
// After a space, so the Kinks' own "Top of the Pops" stays a title.
final _tvShow = RegExp(
  r'\s+(?:[-–—]\s*)?(?:top\s+of\s+the\s+pops|totp)(?:\s+(?:19|20)\d{2})?$',
  caseSensitive: false,
);
// "Bosanac -": the dash a cut bracket left behind ("Bosanac - (Audio 1991)").
final _danglingDash = RegExp(r'\s+[-–—]+$');

/// [title] without the junk at its end, over and over: junk brackets ([_stripJunkSuffix]), a
/// TV show it was shown in ([_tvShow]), a release year after a dash and the dash either leaves
/// dangling — "Đurđevdan - (Audio 1994)" and "Kalashnjikov - (audio) - 1995" are "Đurđevdan" and
/// "Kalashnjikov". Never empty for a non-empty [title]: what would leave nothing stays.
/// With [artist] a take of its own keeps its bracket ([_namesOwnTake]).
String _stripJunkTail(String title, [String artist = '']) {
  var result = title.trim();
  while (true) {
    final next = _stripJunkSuffix(result, artist)
        .replaceFirst(_tvShow, '')
        .replaceFirst(_dashedYear, '')
        .replaceFirst(_danglingDash, '')
        .trim();
    if (next == result || next.isEmpty) return result;
    result = next;
  }
}

(String, String)? _splitSpaced(
  String title, [
  String? Function(String name)? artistNamed,
]) {
  int at(String separator) => _outsideBrackets(title, separator);
  final hyphen = at(' - ');
  // The first dash of any kind: "Julia Michaels – Issues (Acoustic) - Live on V Hits Australia"
  // (2026-12-27).
  final dashes = [hyphen, at(' – '), at(' — ')].where((at) => at > 0).toList()
    ..sort();
  // "#1 – WIELKOMIEJSKA BEZSENNOŚĆ - Taco Hemingway": the title's own dash, then an artist
  // music.db knows.
  final titleFirst =
      hyphen > 0 &&
      artistNamed?.call(title.substring(hyphen + 3).trim()) != null &&
      artistNamed!(title.substring(0, dashes.first).trim()) == null;
  // "John Park(존박) _ Falling MV" (1theK, playlist of 2026-12-18): without a dash, a spaced
  // underscore too.
  for (final at in [if (titleFirst) hyphen, ...dashes, at(' _ ')]) {
    if (at > 0) {
      final artist = title.substring(0, at).trim();
      final song = title.substring(at + 3).trim();
      if (artist.isNotEmpty && song.isNotEmpty) return (artist, song);
    }
  }
  return null;
}

// '"Refugee" - Tom Petty & The Heartbreakers - DAMN THE TORPEDOES': the title in quotes first.
final _quotedFirst = RegExp(r'^\s*["“„«]([^"“”„«»]+)["“”»]\s+[-–—]\s+(.+)$');
// 'Maciek Balcar "Wojna" - oficjalny teledysk', 'Hiroshi Yoshimura "GREEN" (1986)'.
final _quotedAfterName = RegExp(
  r'^([^"“”„«»()\[\]\-–—|:]+?)\s+["“„«]([^"“”„«»]+)["“”»]\s*(.*)$',
);
// "DIE ANTWOORD ft. The Black Goat ‘ALIEN’ (Official Video)": a title in single quotes — the
// name before it holds none, so "Guns N' Roses" is never cut at its apostrophe.
final _singleQuotedAfterName = RegExp(
  r"""^([^'‘’"“”„«»()\[\]\-–—|:]+?)\s+['‘]([^'‘’"“”]+)['’]\s*(.*)$""",
);
// 'Phantom Brave "BAR" OST': the work's soundtrack the quoted song is from.
final _soundtrackAfter = RegExp(
  r'^(?:ost|o\.s\.t\.?|soundtrack)$',
  caseSensitive: false,
);
// "嘘とカメレオン「されど奇術師は賽を振る」MV": Japanese corner brackets holding the title;
// halfwidth ones too, "MINMI｢T.T.T.｣" (playlist "Ну пиздець!", 2026-12-18).
final _cornerQuoted = RegExp(
  r'^([^「」『』｢｣]+?)\s*[「『｢]([^「」『』｢｣]+)[」』｣]\s*(.*)$',
);
// What may follow a cornered title: the upload's own words ("MV", "MUSIC VIDEO").
final _cornerJunk = RegExp(
  r'^(?:(?:official|music|lyric|lyrics|video|clip|mv|m/v|pv|audio|full|hd|hq|4k)\b\s*)+$',
  caseSensitive: false,
);
final _themeBracket = RegExp(
  r'[(（][^()（）]*(?:オープニング|エンディング|主題歌|テーマ)[^()（）]*[)）]',
);
final _featWord = RegExp(r'^(?:ft|feat|featuring)\.?$', caseSensitive: false);
final _lowercaseStart = RegExp(r'^\p{Ll}', unicode: true);

// "КИНО || ПЕРЕМЕН!!!" (2026-12-26): any other "||" is a pipe.
final _doublePipe = RegExp(r'\s*\|\|\s*(?=\S)');
final _doublePipedArtists = RegExp(r'^([^|]+?)\s*\|\|\s*(?=[^|]+\s[-–—]\s)');

// 'GTA 2 (GTA II) - KREZ | E=MC Good Times - "Jacking In Hilltown"': the performer and the
// quoted title credited after what the upload calls it (playlist "Czornobajiwka", 2026-12-22).
final _creditAfterPipe = RegExp(
  r'\S\s*\|\s*([^|"“”]+?)\s+[-–—]\s+["“]([^|"“”]+)["”]\s*$',
);

/// "Artist「Title」" with nothing but the upload's junk after it ([_cornerJunk], junk brackets);
/// `null` otherwise — a version's bracket after it ("「Title」(Live)") is left unread.
(String, String)? _splitCornerQuoted(String title) {
  final m = _cornerQuoted.firstMatch(title);
  if (m == null) return null;
  // "天野月子 MV『蝶』": the video's mark may come before the brackets too.
  final artist = m.group(1)!.replaceFirst(_upperCaseVideoWord, '').trim();
  final song = m.group(2)!.trim();
  // "LiSA『紅蓮華』-MUSiC CLiP-（テレビアニメ「鬼滅の刃」… オープニングテーマ）": what the song opens.
  var rest = m.group(3)!.replaceAll(_themeBracket, ' ');
  for (final bracket in _anyBracket.allMatches(rest)) {
    if (!_isJunkBracket(bracket.group(1)!) &&
        !_junkPhrases.contains(bracket.group(1)!.trim().toLowerCase())) {
      return null;
    }
  }
  rest = rest
      .replaceAll(_anyBracket, ' ')
      .replaceAll(RegExp(r'^\s*[-–—]\s*|\s*[-–—]\s*$'), '')
      .trim();
  if (artist.isEmpty ||
      song.isEmpty ||
      artist.split(_spaces).length > 5 ||
      (rest.isNotEmpty && !_cornerJunk.hasMatch(rest))) {
    return null;
  }
  return (artist, song);
}

/// [artist] with a featured artist's "ft." / "featuring" written as "feat." ("DIE ANTWOORD
/// feat. The Black Goat"), as the other readings give a guest.
String _featSpelled(String artist) {
  final words = artist.split(_spaces);
  final at = words.indexWhere(_featWord.hasMatch);
  if (at <= 0 || at == words.length - 1) return artist;
  return '${words.take(at).join(' ')} feat. ${words.skip(at + 1).join(' ')}';
}

/// A title in quotes beside its artist: '"Title" - Artist[ - album]', or 'Artist "Title"'
/// followed by nothing, brackets or " - junk" — the name before it looking like one (one to
/// five words, none starting with a small letter: 'Ballad of "Mack the Knife"' isn't, but
/// 'Sobel & sanah "…"' is when music.db knows each name); `null` otherwise.
(String, String)? _splitQuoted(
  String title, [
  String? Function(String name)? artistNamed,
]) {
  if (_quotedFirst.firstMatch(title) case final m?) {
    final rest = m.group(2)!.trim();
    final song = m.group(1)!.trim();
    // '"Мроя" - Я - рок-музыкант (1993)': the quotes hold the band music.db knows, the rest
    // is its song (playlist "ффф (2020-02)", 2026-12-11).
    if (artistNamed?.call(song) != null && artistNamed!(rest) == null) {
      final head = _splitSpaced(rest)?.$1 ?? rest;
      if (artistNamed(head) == null) return (song, rest);
    }
    final artist = _splitSpaced(rest)?.$1 ?? rest;
    return artist.isEmpty || song.isEmpty ? null : (artist, song);
  }
  if (_splitCornerQuoted(title) case final split?) return split;
  if (artistNamed != null) {
    if (_showThenQuoted(title, artistNamed) case final split?) return split;
  }
  final m =
      _quotedAfterName.firstMatch(title) ??
      _singleQuotedAfterName.firstMatch(title);
  if (m == null) return null;
  var artist = m.group(1)!.trim();
  final song = m.group(2)!.trim();
  final rest = m.group(3)!.replaceAll(_anyBracket, ' ').trim();
  bool known(String credit) =>
      artistNamed != null &&
      (artistNamed(credit) != null ||
          (artistCreditParts(credit)?.every((p) => artistNamed(p) != null) ??
              false));
  // 'GTA 4 "The Journey" - Tangerine Dream - Remote Viewing': a game's radio station named in
  // quotes, then "Artist - Title" with an artist music.db knows (playlist "ффф (2020-02)").
  if (artistNamed != null && RegExp(r'^[-–—]\s').hasMatch(m.group(3)!.trim())) {
    final after = m.group(3)!.trim().replaceFirst(RegExp(r'^[-–—]\s*'), '');
    if (_splitSpaced(after) case (final name, final track)
        when artistNamed(name) != null) {
      return (name, track);
    }
    // 'Ogenj & FA “Koprivnica” - Kaj nebi bilo' (playlist "Ну пиздець!", 2026-12-18): the
    // quotes are part of a joined credit of artists music.db knows (the folklore ensemble "FA
    // Koprivnica"), the song comes after the dash.
    final credit = '$artist $song';
    if (after.isNotEmpty &&
        normalizeForSearch(after.replaceAll(_junkOnlyWords, ' ')).isNotEmpty &&
        known(credit)) {
      return (credit, after);
    }
  }
  final words = artist.split(_spaces);
  // Only the main artist's words count: "DIE ANTWOORD ft. The Black Goat".
  final feat = words.indexWhere(_featWord.hasMatch);
  final mainWords = feat > 0 ? feat : words.length;
  final soundtrack = _soundtrackAfter.hasMatch(rest);
  if (song.isEmpty ||
      mainWords > 5 ||
      (words.any(
            (w) => _lowercaseStart.hasMatch(w) && !_artistJoiner.hasMatch(w),
          ) &&
          !known(withoutFeatCredits(artist) ?? artist)) ||
      (rest.isNotEmpty && !soundtrack && !RegExp(r'^[-–—]\s').hasMatch(rest))) {
    return null;
  }
  artist = _featSpelled(artist);
  // 'Phantom Brave "BAR" OST': the song of the work's soundtrack, music.db's "Phantom Brave OST".
  if (soundtrack) artist = '$artist OST';
  return (artist, song);
}

/// 'P3 Christine Live: AURORA "Believer" (Imagine Dragons cover)' by NRK P3 (playlist
/// "Pidvallia", 2026-12-20): a show's name before a colon, then `<artist> "<title>"` with an
/// artist music.db knows ([artistNamed]) — the artist and the title, with a version's or a
/// cover's bracket after the quotes kept on it. `null` for any other title, also when anything
/// else follows the quotes.
(String, String)? _showThenQuoted(
  String title,
  String? Function(String name) artistNamed,
) {
  final at = _outsideBrackets(title, ': ');
  if (at <= 0) return null;
  final m = _quotedAfterName.firstMatch(title.substring(at + 2).trim());
  if (m == null) return null;
  final artist = m.group(1)!.trim();
  final song = m.group(2)!.trim();
  final rest = m.group(3)!;
  if (song.isEmpty ||
      artistNamed(artist) == null ||
      normalizeForSearch(rest.replaceAll(_anyBracket, ' ')).isNotEmpty) {
    return null;
  }
  return (
    artist,
    [
      song,
      for (final bracket in _anyBracket.allMatches(rest))
        if (_versionMarker.hasMatch(bracket.group(1)!)) bracket.group(0)!,
    ].join(' '),
  );
}

// "Fifa 2000 Soundtrack", "Tekken 5 OST": a game's or film's compilation named first.
final _compilationName = RegExp(
  r'\b(?:soundtrack|ost|o\.s\.t\.?)$',
  caseSensitive: false,
);

// "Cruel Cruel World (Willie Nelson's Version) - Red Dead Redemption 2 Soundtrack"
// (2026-12-29): the bracket tells the song from a work ("Fairy Tail - Main Theme OST").
final _versionBracket = RegExp(r'\bversion\s*[)\]]$', caseSensitive: false);

final _endsWithNumber = RegExp(r'\d$');

/// "Fifa 2000 Soundtrack - Gay Dad - Joy!", "FIFA 12 Soundtrack- Alex Metric and Steve- Open
/// Your Eyes": a compilation's name before "Artist - Title" goes, or before "Title by Artist"
/// ("CYBERPUNK 2077 SOUNDTRACK - DELICATE WEAPON by Grimes & Lizzy Wizzy", 2026-12-26 —
/// [titleByKnownArtist]); [split] itself otherwise, also when the "artist" is a numbered place in
/// the work ("Doom II OST - Map 23 - Bye Bye American Pie", 2026-12-29) and neither part an
/// artist music.db knows — another unknown name stays the artist ("The Champs - Tequila").
(String, String)? _withoutCompilation(
  (String, String)? split,
  String? Function(String name)? artistNamed,
) {
  if (split == null || !_compilationName.hasMatch(split.$1)) return split;
  final names = split.$2;
  if (_splitSpaced(names) ?? _splitGlued(names) case final inner?
      when artistNamed == null ||
          !_endsWithNumber.hasMatch(inner.$1) ||
          _namesKnownArtist(inner.$1, artistNamed) ||
          _namesKnownArtist(inner.$2, artistNamed)) {
    return inner;
  }
  final by = artistNamed == null
      ? null
      : titleByKnownArtist(names, artistNamed);
  return by == null ? split : (by.artist, by.title);
}

/// [title] without a last "` - <channel>`" or "` - <channel> <word>`" part ("… - BBC Arts" by BBC):
/// the channel naming itself, not the artist or the song; `null` when there's none.
String? _withoutChannelPart(String title, String channel) {
  final name = normalizeForSearch(_cleanChannel(channel));
  if (name.length < 2) return null;
  final dashes = [
    for (final m in RegExp(r'\s[-–—]\s').allMatches(title))
      if (_depthAt(title, m.start) == 0) m,
  ];
  if (dashes.isEmpty) return null;
  final last = dashes.last;
  final left = title.substring(0, last.start).trim();
  final right = normalizeForSearch(title.substring(last.end));
  if (left.isEmpty ||
      !(right == name ||
          (right.startsWith('$name ') &&
              !right.substring(name.length + 1).contains(' ')))) {
    return null;
  }
  return left;
}

// "Orkestra Obsolete play Blue Monday using 1930s instruments".
final _performs = RegExp(
  r'^(.+?)\s+(?:plays?|performs?)\s+(.+?)(?:\s+(?:using|on|with|at|in|for|live)\s.*)?$',
  caseSensitive: false,
);

/// "`<Artist> play(s) <Title> using …`" — only read in a broadcaster's video whose title named
/// the channel at its end ([_withoutChannelPart]), where a sentence is the usual title.
(String, String)? _splitPerforms(String title) {
  final m = _performs.firstMatch(title);
  if (m == null) return null;
  final artist = m.group(1)!.trim();
  final song = m.group(2)!.trim();
  return artist.isEmpty || song.isEmpty ? null : (artist, song);
}

final _coverPart = RegExp(
  r'^(.+?)\s+[-–—]\s+(?:[^\s-]+\s+){0,2}cover\b',
  caseSensitive: false,
);
final _coverWordOutside = RegExp(r'\bcover\b', caseSensitive: false);
final _guestAfter = RegExp(
  r'\b(?:feat\.?|ft\.?|featuring)\s+(.+)$',
  caseSensitive: false,
);

/// "Black Hole Sun - Vintage Soundgarden Cover ft. Haley Reinhart" by PostmodernJukebox: a
/// right part describing a cover the channel plays — "Cover" with a guest after it, or starting
/// with "Vintage" — makes the left part the title and the channel the artist, with the guest as
/// "feat." and the covered artist when music.db knows the words before "Cover" end with one
/// ("Vintage 1930's Jazz Wham! Cover" — Wham!). `null` for any other title, and when the left
/// part is the channel's name or an artist music.db knows ("Radiohead - Creep Cover").
({String? guest, String? original})? _styledCover(
  String left,
  String right,
  String channel,
  String? Function(String name)? artistNamed,
) {
  final outside = right.replaceAll(_anyBracket, ' ').trim();
  final cover = _coverWordOutside.firstMatch(outside);
  if (cover == null) return null;
  final guest = _guestAfter
      .firstMatch(outside.substring(cover.end))
      ?.group(1)
      ?.trim();
  if (guest == null && !outside.toLowerCase().startsWith('vintage ')) {
    return null;
  }
  final name = normalizeForSearch(_cleanChannel(channel)).replaceAll(' ', '');
  if (normalizeForSearch(left).replaceAll(' ', '') == name ||
      artistNamed?.call(left) != null) {
    return null;
  }
  String? original;
  if (artistNamed != null) {
    final words = outside.substring(0, cover.start).trim().split(_spaces);
    for (var i = 0; i < words.length && original == null; i++) {
      original = artistNamed(words.skip(i).join(' '));
    }
  }
  return (guest: guest, original: original);
}

/// "Hab ne Tante aus Marokko - Kinderlieder zum Mitsingen | Sing Kinderlieder" by "Sing mit mir
/// - Kinderlieder": the part after the pipe, made of the channel's words, is the artist, and
/// the left of the dash the song — when the right of the dash starts with one of the channel's
/// words (a description of the channel's videos) and the left has none of them and isn't an
/// artist music.db knows. `null` for any other title.
(String, String)? _channelPipeArtist(
  String title,
  String channel,
  String? Function(String name)? artistNamed,
) {
  final parts = title.split(_pipe);
  if (parts.length != 2) return null;
  final split = _splitSpaced(parts.first.trim());
  final artist = parts.last.trim();
  if (split == null || artist.isEmpty) return null;
  final channelWords = normalizeForSearch(_cleanChannel(channel))
      .split(' ')
      .where((w) => w.isNotEmpty)
      .toSet();
  List<String> words(String text) =>
      normalizeForSearch(text.replaceAll(_anyBracket, ' '))
          .split(' ')
          .where((w) => w.isNotEmpty)
          .toList();
  final artistWords = words(artist);
  final description = words(split.$2);
  if (artistWords.isEmpty ||
      !artistWords.every(channelWords.contains) ||
      description.isEmpty ||
      description.first.length < 4 ||
      !channelWords.contains(description.first) ||
      words(split.$1).any(channelWords.contains) ||
      artistNamed?.call(split.$1) != null) {
    return null;
  }
  return (artist, split.$1);
}

/// "HALINA FRACKOWIAK -Papierowy ksiezyc": a space only before the dash, after an artist
/// music.db knows ([artistNamed]); never before a version ("Song -live").
(String, String)? _splitBeforeTitle(
  String title,
  String? Function(String name)? artistNamed,
) {
  final at = _dashBeforeTitle.firstMatch(title);
  if (at == null || at.start == 0 || _depthAt(title, at.start) > 0) return null;
  final artist = title.substring(0, at.start).trim();
  final song = title.substring(at.end).trim();
  if (artistNamed == null || versionKindOf(song) != null) return null;
  if ((artistNamed(artist) ?? artistNamed('The $artist')) != null) {
    return (artist, song);
  }
  // "My House -Flo Rida (AUDIO ONLY)": the title first.
  final named = _artistAfterTitle(artist, song, artistNamed);
  return named == null ? null : (named, artist);
}

/// "Renata Przemyk- Aniolek": a dash right after the artist, a space after it.
(String, String)? _splitGlued(String title) {
  final at = _gluedDash
      .allMatches(title)
      .where((m) => _depthAt(title, m.start) == 0)
      .firstOrNull;
  if (at == null) return null;
  final artist = title.substring(0, at.start).trim();
  final song = title.substring(at.end).trim();
  return artist.isEmpty || song.isEmpty ? null : (artist, song);
}

/// Words a "`<song> - <junk>`" title's right part is made of (lite counterpart of the
/// junk-only-title check of MusicDatabase's song request recovery).
final _junkOnlyWords = RegExp(
  r'\b(official|music|lyric|lyrics|video|videoclip|clip|audio|visualiser|visualizer|'
  r'animation|animated|hd|hq|4k|teledysk|tekst|oficial|officiel)\b',
  caseSensitive: false,
);

/// [right] holds nothing but junk words once brackets are dropped ("Lyric Video (English /
/// French)"), or nothing but subtitle words ([_isSubtitleJunk]: "English Sub"). Not when [left] is the channel's own name: then it is the artist ("India.Arie -
/// Video" by India.Arie), nor without a channel to take the artist from.
bool _isJunkOnly(String right, String left, String channel) {
  final words = right.replaceAll(_anyBracket, ' ');
  if (normalizeForSearch(words).isEmpty ||
      (normalizeForSearch(words.replaceAll(_junkOnlyWords, ' ')).isNotEmpty &&
          !_isSubtitleJunk(words))) {
    return false;
  }
  final name = normalizeForSearch(_cleanChannel(channel)).replaceAll(' ', '');
  return name.isNotEmpty &&
      normalizeForSearch(left).replaceAll(' ', '') != name;
}

/// "DawidPodsiadloVEVO" → "DawidPodsiadlo", "Kamp! Official" → "Kamp!", "OfficialClutch" →
/// "Clutch": "Official" is never part of a name, so it goes in any case.
String _cleanChannel(String channel) => _orIfEmpty(
  channel
      .trim()
      .replaceFirst(_officialPrefix, '')
      .replaceAll(_channelSuffix, '')
      .trim(),
  channel.trim(),
);

final _officialPrefix = RegExp(
  r'^(?:[Oo]fficial\s+|Official(?=\p{Lu}))',
  unicode: true,
);
// "シンリズム OFFICIAL CHANNEL", "嘘とカメレオンofficial", "EnejOficjalny", "Céu (Oficial)": not part
// of the artist's name, but for the few music.db knows by it ([_channelArtist]).
final _channelSuffix = RegExp(
  r'\s*(?:VEVO|Official(?:\s+(?:Channel|YouTube(?:\s+Channel)?))?|Oficjalny'
  r'|[(\[]\s*(?:Official|Oficial|Officiel|Oficjalny)(?:\s+Channel)?\s*[)\]])$'
  r'|\s+(?:Oficial|Officiel)$',
  caseSensitive: false,
);
// "PomplamooseMusic", "Pomplamoose Music": glued only after a small letter, so "BIGMUSIC" stays.
final _musicSuffix = RegExp(
  r'(?:\s+[Mm]usic|(?<=\p{Ll})Music)$',
  unicode: true,
);
final _featSuffix = RegExp(r'\s+feat\.\s.*$');
// "TheCranberriesTV": a channel's "TV" glued to the name, after a small letter (so "MTV" stays);
// "Puddle Of Mudd TV" (2026-12-26): apart, after two words or more.
final _tvSuffix = RegExp(r'(?:(?<=\p{Ll})|(?<=\S\s+\S+)\s+)TV$', unicode: true);

/// [name] without a "TV" at its end ("TheCranberriesTV" → "TheCranberries"), the way an
/// artist's old channel was named; `null` without one. The caller checks music.db knows the
/// rest.
String? withoutTvSuffix(String name) {
  final bare = name.trim().replaceFirst(_tvSuffix, '');
  return bare == name.trim() || bare.isEmpty ? null : bare;
}

/// The artist a channel stands for when the video's title names none ([parseYouTubeTrack]):
/// [_cleanChannel]'s name, and without a "Music" suffix too ("PomplamooseMusic" → Pomplamoose)
/// when music.db knows that name ([artistNamed]) or [videoTitle] names it — never when music.db
/// knows the channel's whole name as an artist. A pipe part "`<artist> ft. <guest>`" of the
/// title ("Les Yeux Noirs (Dark Eyes) | Django Reinhardt | Pomplamoose ft. The Vignes Rooftop
/// Revival") adds the guest as "feat.".
String _channelArtist(
  String channel,
  String videoTitle,
  String? Function(String name)? artistNamed,
) {
  var name = _cleanChannel(channel);
  if (artistNamed?.call(name) == null) {
    // "Mariachi Vargas Oficial" is the artist's name in music.db.
    if (artistNamed?.call(channel) case final known?) name = known;
  }
  if (artistNamed?.call(name) == null) {
    final bare = _cleanChannel(name.replaceFirst(_musicSuffix, ''));
    if (bare != name &&
        (artistNamed?.call(bare) != null || _titleNames(videoTitle, bare))) {
      name = bare;
    } else if (artistNamed?.call(withoutTvSuffix(name) ?? '')
        case final known?) {
      name = known;
    }
  }
  for (final part in videoTitle.split(_pipe).skip(1)) {
    final guest = RegExp(
      '^${RegExp.escape(name)}\\s+(?:feat\\.?|ft\\.?|featuring)\\s+(.+)\$',
      caseSensitive: false,
    ).firstMatch(part.trim());
    if (guest != null) return '$name feat. ${guest.group(1)!.trim()}';
  }
  return name;
}

/// [videoTitle] holds [name] as whole words (at least four letters, so "The" doesn't count).
bool _titleNames(String videoTitle, String name) {
  final key = normalizeForSearch(name);
  if (key.replaceAll(' ', '').length < 4) return false;
  return ' ${normalizeForSearch(videoTitle)} '.contains(' $key ');
}

// "LP [Full Album]", "EP (2017 - Full EP Stream)": what's left of a self-titled release's name.
final _releaseWord = RegExp(
  r'^(?:lp|ep|album|mixtape|demo)\b(?:\s*[(\[].*)?$',
  caseSensitive: false,
);

/// `SIAMÉS "Summer Nights"` from channel "SIAMES": the artist repeated at the start of the
/// title, with a bracket right after it — the artist's logo ("alt-J (∆) Breezeblocks").
String _stripArtist(String song, String artist) {
  if (artist.isEmpty) return song;
  // "【Ado】レディメイド" on Ado's channel.
  if (_leadingSquareBracket.firstMatch(song) case final m?
      when normalizeForSearch(m[1]) == normalizeForSearch(artist)) {
    return m[2]!.trim();
  }
  final lowerSong = song.toLowerCase();
  final lowerArtist = artist.toLowerCase();
  if (lowerSong.startsWith('$lowerArtist ') && song.length > artist.length) {
    // "The Beatles - The Beatles - While My Guitar Gently Weeps": the doubled name's dash.
    final rest = song
        .substring(artist.length)
        .trim()
        .replaceFirst(_leadingSeparator, '');
    final bare = rest.replaceFirst(_leadingBracket, '').trim();
    // "Skinshape - Skinshape LP [Full Album]": a release named after the artist keeps its name.
    if (_releaseWord.hasMatch(bare)) return song;
    // "Defekt Muzgó - Defekt Muzgó (HQ)", "Last Rhythm - Last Rhythm (Original Club Mix)"
    // (2026-12-24): a self-titled song, never the bracket as its title.
    return bare.isEmpty ? song : bare;
  }
  return song;
}
