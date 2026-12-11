import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/album_covers.dart';
import '../data/album_link.dart';
import '../data/combined_search.dart';
import '../data/database_sync.dart';
import '../data/song_catalog.dart';
import '../data/youtube_library.dart';
import '../l10n.dart';
import '../playback/downloads.dart';
import '../playback/youtube_playback.dart';
import '../theme.dart';
import 'cover_art.dart';
import 'scrolling_text.dart';
import 'song_cover.dart';
import 'song_names.dart';
import 'themed_icon.dart';

/// One round button of the share sheet; [onTap] `null` shows it dimmed, and tapping it then
/// shows [unavailable] (why it can't be used).
class ShareOption {
  const ShareOption({
    required this.icon,
    required this.label,
    this.onTap,
    this.unavailable,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final String? unavailable;
}

/// "Udostępnij": a preview card of what's shared over a row of round buttons, laid out like the
/// reference app's share sheet. The sheet closes before an option runs.
Future<void> showShareSheet(
  BuildContext context, {
  required String title,
  required String subtitle,
  required Widget cover,
  required Color tint,
  required List<ShareOption> options,
}) {
  final messenger = ScaffoldMessenger.of(context);
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheetContext) {
      final palette = sheetContext.palette;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  borderRadius: palette.radius(12),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [tint, Color.lerp(tint, palette.background, 0.6)!],
                  ),
                ),
                child: Column(
                  children: [
                    cover,
                    const SizedBox(height: 16),
                    ScrollingText(
                      title,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      style: const TextStyle(
                        fontSize: AppFontSize.section,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: palette.textSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final option in options)
                    _ShareButton(
                      option: option,
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        final onTap = option.onTap;
                        if (onTap != null) {
                          onTap();
                        } else if (option.unavailable != null) {
                          messenger.showSnackBar(
                            SnackBar(content: Text(option.unavailable!)),
                          );
                        }
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Where a shared playlist link leads, for the "Otwórz w …" button.
enum ShareTarget { youtube, spotify }

/// A playlist's link: Kopiuj link, Otwórz w YouTube / Spotify, Więcej (the phone's share sheet).
/// [makeOnYouTube] takes the middle place for a playlist made on the phone: "Utwórz na
/// YouTube" while it has no [link] (the other two dimmed), "Dokończ…" ([unfinished]) when
/// making it stopped half-way.
Future<void> showLinkShareSheet(
  BuildContext context, {
  required Uri? link,
  required ShareTarget target,
  required String title,
  required String subtitle,
  required Widget cover,
  required Color tint,
  VoidCallback? makeOnYouTube,
  bool unfinished = false,
}) {
  final messenger = ScaffoldMessenger.of(context);
  final noLink = l10n.shareSheetNoLink;
  return showShareSheet(
    context,
    title: title,
    subtitle: subtitle,
    cover: cover,
    tint: tint,
    options: [
      ShareOption(
        icon: Icons.link,
        label: l10n.shareSheetCopyLink,
        onTap: link == null
            ? null
            : () async {
                await Clipboard.setData(ClipboardData(text: link.toString()));
                messenger.showSnackBar(
                  SnackBar(content: Text(l10n.shareSheetLinkCopied)),
                );
              },
        unavailable: noLink,
      ),
      if (makeOnYouTube != null)
        ShareOption(
          icon: Icons.playlist_add,
          label: unfinished
              ? l10n.shareSheetFinishOnYouTube
              : l10n.shareSheetMakeOnYouTube,
          onTap: makeOnYouTube,
        )
      else if (link != null)
        ShareOption(
          icon: target == ShareTarget.youtube
              ? Icons.smart_display_outlined
              : Icons.graphic_eq,
          label: target == ShareTarget.youtube
              ? l10n.shareSheetOpenInYouTube
              : l10n.shareSheetOpenInSpotify,
          onTap: () async {
            final opened = target == ShareTarget.youtube
                ? await openInYouTube(link)
                : await _openSpotify(link);
            if (!opened) {
              messenger.showSnackBar(
                SnackBar(content: Text(l10n.shareSheetOpenFailed)),
              );
            }
          },
        ),
      ShareOption(
        icon: Icons.more_horiz,
        label: l10n.shareSheetMore,
        onTap: link == null ? null : () => _shareLink(link, title),
        unavailable: noLink,
      ),
    ],
  );
}

/// A song: its YouTube video, its Spotify track, or its audio file. YouTube and Spotify hand the
/// link to the phone's share sheet, "Plik" the file the phone has (its own, a downloaded server
/// file or YouTube audio in the cache); each is dimmed when there's none.
Future<void> showSongShareSheet(
  BuildContext context,
  SearchHit hit, {
  required String idPrefix,
}) {
  // A video may have been found since the row was made.
  final song = withPhoneYouTube(hit, YouTubeLibraryScope.of(context));
  final videoId = song.youtubeVideoId;
  final spotify = song.spotifyUri;
  final subject = '${song.artistLabel} – ${song.title}';
  final file = song.onPhone
      ? File(song.phoneFiles.first.filePath)
      : DownloadsScope.maybeOf(context)?.fileOf(song);
  return showShareSheet(
    context,
    title: song.shownTitle(context),
    subtitle: song.shownArtist(context),
    cover: SongCover(cover: CoverRequest.of(song), size: 160),
    tint: context.palette.colorForSeed(song.coverSeed),
    options: [
      ShareOption(
        icon: Icons.smart_display_outlined,
        label: 'YouTube',
        onTap: videoId == null
            ? null
            : () => _shareLink(youTubeWatchUri(videoId), subject),
        unavailable: song.youTube == YouTubeLink.unknown
            ? l10n.shareSheetNoVideoYet
            : l10n.shareSheetNotOnYouTube,
      ),
      ShareOption(
        icon: Icons.graphic_eq,
        label: 'Spotify',
        onTap: spotify == null ? null : () => _shareLink(spotify, subject),
        unavailable: l10n.shareSheetNoSpotifyLink,
      ),
      ShareOption(
        icon: Icons.audio_file_outlined,
        label: l10n.shareSheetFile,
        onTap: file == null
            ? null
            : () => SharePlus.instance.share(
                ShareParams(files: [XFile(file.path)], subject: subject),
              ),
        unavailable: l10n.shareSheetNoFile,
      ),
    ],
  );
}

/// A music.db album ([album], `albums.id` [albumId], its songs [hits]): its Leina Player link —
/// "Kopiuj link" and "Więcej" (the phone's share sheet) — which opens the album in the app of
/// whoever taps it, and its Spotify album when music.db has one. An album music.db doesn't
/// know (only the phone's files name it) has no link.
Future<void> showAlbumShareSheet(
  BuildContext context, {
  required String album,
  required int? albumId,
  required List<SearchHit> hits,
}) async {
  final sync = DatabaseSyncScope.maybeOf(context);
  final artistHit = albumArtistHit(hits);
  final artist = artistHit?.artistLabel;
  final link = albumId == null
      ? null
      : AlbumLink(id: albumId, title: album, artist: artist).toUri();
  final spotify = albumId == null || sync == null
      ? null
      : await readAlbumSpotifyLink(sync, albumId);
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  final first = hits.firstOrNull;
  final title = first?.shownAlbum(context) ?? album;
  final subject = artist == null ? title : '$artist – $title';
  final noLink = l10n.shareSheetAlbumNoLink;
  return showShareSheet(
    context,
    title: title,
    subtitle: artistHit?.shownArtist(context) ?? l10n.songTileAlbum,
    cover: first == null
        ? CoverArt(seed: album, size: 160, icon: Icons.album)
        : SongCover(cover: CoverRequest.of(first), size: 160),
    tint: context.palette.colorForSeed(album),
    options: [
      ShareOption(
        icon: Icons.link,
        label: l10n.shareSheetCopyLink,
        onTap: link == null
            ? null
            : () async {
                await Clipboard.setData(ClipboardData(text: link.toString()));
                messenger.showSnackBar(
                  SnackBar(content: Text(l10n.shareSheetLinkCopied)),
                );
              },
        unavailable: noLink,
      ),
      ShareOption(
        icon: Icons.graphic_eq,
        label: 'Spotify',
        onTap: spotify == null ? null : () => _shareLink(spotify, subject),
        unavailable: l10n.shareSheetAlbumNoSpotifyLink,
      ),
      ShareOption(
        icon: Icons.more_horiz,
        label: l10n.shareSheetMore,
        onTap: link == null ? null : () => _shareLink(link, subject),
        unavailable: noLink,
      ),
    ],
  );
}

/// A song of [hits] by the album's artist: the artist of at least half of its songs (a guest
/// on one song — "A, B" — doesn't make it a various-artists album); `null` for a compilation.
@visibleForTesting
SearchHit? albumArtistHit(List<SearchHit> hits) {
  final counts = <String, int>{};
  for (final hit in hits) {
    counts[hit.artistLabel] = (counts[hit.artistLabel] ?? 0) + 1;
  }
  final top = counts.entries.fold<MapEntry<String, int>?>(
    null,
    (best, e) => best == null || e.value > best.value ? e : best,
  );
  if (top == null || top.value * 2 < hits.length) return null;
  return hits.firstWhere((hit) => hit.artistLabel == top.key);
}

Future<void> _shareLink(Uri link, String subject) => SharePlus.instance.share(
  ShareParams(text: link.toString(), subject: subject),
);

/// The Spotify app when it's installed (it claims its own links), the browser otherwise.
Future<bool> _openSpotify(Uri link) async {
  try {
    if (await launchUrl(link, mode: LaunchMode.externalNonBrowserApplication)) {
      return true;
    }
  } catch (_) {
    // No app claims the link; fall through to the browser.
  }
  return launchUrl(link, mode: LaunchMode.externalApplication);
}

class _ShareButton extends StatelessWidget {
  const _ShareButton({required this.option, required this.onTap});

  final ShareOption option;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final available = option.onTap != null;
    final color = available
        ? palette.textPrimary
        : palette.textSecondary.withValues(alpha: 0.4);
    return SizedBox(
      width: 80,
      child: InkWell(
        borderRadius: palette.radius(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              CircleAvatar(
                radius: 26,
                backgroundColor: palette.chip,
                child: ThemedIcon(option.icon, color: color),
              ),
              const SizedBox(height: 8),
              Text(
                option.label,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: AppFontSize.small, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
