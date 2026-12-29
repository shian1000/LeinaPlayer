import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/account.dart';
import '../l10n.dart';
import '../theme.dart';
import 'scrolling_text.dart';
import 'themed_icon.dart';

class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({super.key, this.radius = 16, this.onTap});

  final double radius;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final account = AccountScope.maybeOf(context);
    final name = account?.loggedIn ?? false ? account!.userName! : null;
    return GestureDetector(
      onTap: onTap,
      child: CircleAvatar(
        radius: radius,
        backgroundColor: palette.accent,
        child: name == null
            ? ThemedIcon(
                Icons.person,
                color: palette.onAccent,
                size: radius * 1.2,
              )
            : Text(
                name.characters.first.toUpperCase(),
                style: TextStyle(
                  color: palette.onAccent,
                  fontSize: radius,
                  fontWeight: FontWeight.bold,
                ),
              ),
      ),
    );
  }
}

/// Filter chip used on Home ("Wszystko"/"Muzyka"/…) and in the Library.
class PillChip extends StatelessWidget {
  const PillChip({
    super.key,
    required this.label,
    this.selected = false,
    this.icon,
    this.trailingIcon,
    this.outlined = false,
    this.excluded = false,
    this.onTap,
    this.onLongPress,
  });

  final String label;
  final bool selected;

  /// "Bez tego": the label struck through, in the theme's error colour like the border.
  final bool excluded;

  /// An accent border, marking the chip whether or not it's [selected].
  final bool outlined;

  /// Before and after the label, in its colour.
  final IconData? icon;
  final IconData? trailingIcon;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final error = Theme.of(context).colorScheme.error;
    final color = excluded
        ? error
        : selected
        ? palette.onAccent
        : palette.textPrimary;
    final text = Text(
      label,
      style: TextStyle(
        fontSize: AppFontSize.small,
        color: color,
        decoration: excluded ? TextDecoration.lineThrough : null,
        decorationColor: color,
      ),
    );
    return Material(
      color: selected ? palette.accent : palette.chip,
      shape: outlined || excluded
          ? palette.pillShape.copyWith(
              side: BorderSide(
                color: excluded
                    ? error
                    : selected
                    ? palette.textPrimary
                    : palette.accent,
                width: 1.5,
              ),
            )
          : palette.pillShape,
      child: InkWell(
        customBorder: palette.pillShape,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: icon == null && trailingIcon == null
              ? text
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    if (icon case final icon?)
                      ThemedIcon(icon, size: 16, color: color),
                    Flexible(child: text),
                    if (trailingIcon case final icon?)
                      ThemedIcon(icon, size: 16, color: color),
                  ],
                ),
        ),
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.icon, this.trailing});

  final String text;

  /// Before the text, e.g. the pin of a pinned Home section.
  final IconData? icon;

  /// At the right end, e.g. a section's "⋯".
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (palette.panelHeaders) {
      return palette.gripHeaders
          ? _GripTitleBar(text, icon: icon, trailing: trailing)
          : palette.chamfered
          ? _TabTitleBar(text, icon: icon, trailing: trailing)
          : _PanelTitleBar(text, icon: icon, trailing: trailing);
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 20, trailing == null ? 16 : 4, 10),
      child: Row(
        children: [
          if (icon != null) ...[
            ThemedIcon(icon, size: 20, color: palette.accent),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: ScrollingText(
              text,
              style: const TextStyle(
                fontSize: AppFontSize.section,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Section heading styled as the title bar of a retro desktop window ("NAZWA ×").
class _PanelTitleBar extends StatelessWidget {
  const _PanelTitleBar(this.text, {this.icon, this.trailing});

  final String text;
  final IconData? icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 20, 16, 10),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      color: palette.outline ?? palette.surfaceHigh,
      child: Row(
        children: [
          if (icon != null) ...[
            ThemedIcon(icon, size: 16, color: palette.textPrimary),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: ScrollingText(
              text.toUpperCase(),
              style: TextStyle(
                fontSize: AppFontSize.small,
                fontWeight: FontWeight.bold,
                letterSpacing: 1,
                color: palette.textPrimary,
              ),
            ),
          ),
          trailing ??
              Text(
                '×',
                style: TextStyle(
                  fontSize: AppFontSize.listTitle,
                  color: palette.textPrimary,
                ),
              ),
        ],
      ),
    );
  }
}

/// Section heading between two runs of grip stripes, like the title bar of an old desktop
/// player's window.
class _GripTitleBar extends StatelessWidget {
  const _GripTitleBar(this.text, {this.icon, this.trailing});

  final String text;
  final IconData? icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final stripes = Expanded(
      child: SizedBox(
        height: 11,
        child: CustomPaint(painter: _GripPainter(palette.badge)),
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 20, trailing == null ? 16 : 4, 10),
      child: Row(
        children: [
          stripes,
          const SizedBox(width: 8),
          if (icon != null) ...[
            ThemedIcon(icon, size: 16, color: palette.badge),
            const SizedBox(width: 6),
          ],
          Flexible(
            flex: 4,
            child: ScrollingText(
              text.toUpperCase(),
              style: TextStyle(
                fontSize: AppFontSize.small,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.5,
                color: palette.badge,
              ),
            ),
          ),
          const SizedBox(width: 8),
          stripes,
          ?trailing,
        ],
      ),
    );
  }
}

/// The title bar of an old desktop player's window ([AppPalette.windowTitleBar]), drawn like the
/// theme's section headings ([SectionTitle]): [title] between grip stripes ([AppPalette.gripHeaders]),
/// on a tab with a cut corner and a line ([AppPalette.chamfered]), or on a bar of the frames'
/// colour; a small square button at each end.
class WindowTitleBar extends StatelessWidget {
  const WindowTitleBar({
    super.key,
    required this.title,
    required this.width,
    required this.leading,
    this.trailing,
  });

  final String title;
  final double width;
  final WindowTitleButton leading;

  /// None keeps its place empty, so the title stays in the middle.
  final WindowTitleButton? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final frame = palette.outline ?? palette.surfaceHigh;
    final grip = palette.gripHeaders || !palette.panelHeaders;
    final bar = !grip && !palette.chamfered;
    Widget stripes() => Expanded(
      child: SizedBox(
        height: 11,
        child: CustomPaint(painter: _GripPainter(palette.badge)),
      ),
    );
    final name = title.toUpperCase();
    final List<Widget> middle;
    if (grip) {
      middle = [
        stripes(),
        const SizedBox(width: 8),
        Text(
          name,
          maxLines: 1,
          style: TextStyle(
            fontSize: AppFontSize.caption,
            letterSpacing: 1.5,
            color: palette.badge,
          ),
        ),
        const SizedBox(width: 8),
        stripes(),
      ];
    } else if (bar) {
      middle = [
        Expanded(
          child: Text(
            name,
            maxLines: 1,
            style: TextStyle(
              fontSize: AppFontSize.caption,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.5,
              color: palette.textPrimary,
            ),
          ),
        ),
      ];
    } else {
      middle = [
        Container(
          padding: const EdgeInsets.fromLTRB(8, 2, 14, 2),
          decoration: ShapeDecoration(
            color: frame,
            shape: const ChamferedBorder(cut: 8),
          ),
          child: Text(
            name,
            maxLines: 1,
            style: TextStyle(
              fontSize: AppFontSize.caption,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.5,
              color: palette.textPrimary,
            ),
          ),
        ),
        Expanded(child: Divider(color: frame, height: 1)),
      ];
    }
    return SizedBox(
      width: width,
      height: 32,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: bar ? frame : palette.surface,
          shape: palette.boxShape(0),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 8),
              ...middle,
              const SizedBox(width: 8),
              trailing ?? const SizedBox(width: 22),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small raised square button of a [WindowTitleBar].
class WindowTitleButton extends StatelessWidget {
  const WindowTitleButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: palette.chip,
        shape: palette.boxShape(0),
        child: InkWell(
          customBorder: palette.boxShape(0),
          onTap: onTap,
          child: SizedBox.square(
            dimension: 22,
            child: ThemedIcon(icon, size: 16, color: palette.textPrimary),
          ),
        ),
      ),
    );
  }
}

class _GripPainter extends CustomPainter {
  const _GripPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (var y = 1.0; y + 1 <= size.height; y += 3) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 1), paint);
    }
  }

  @override
  bool shouldRepaint(_GripPainter old) => old.color != color;
}

/// Section heading as a filled tab with a cut corner, then a thin line in the same colour to the
/// edge — the panel labels of cyberpunk HUD wallpapers.
class _TabTitleBar extends StatelessWidget {
  const _TabTitleBar(this.text, {this.icon, this.trailing});

  final String text;
  final IconData? icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colour = palette.outline ?? palette.accent;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 20, trailing == null ? 16 : 4, 10),
      child: Row(
        children: [
          Flexible(
            flex: 4,
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 3, 18, 3),
              decoration: ShapeDecoration(
                color: colour,
                shape: const ChamferedBorder(cut: 10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    ThemedIcon(icon, size: 16, color: palette.textPrimary),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: ScrollingText(
                      text.toUpperCase(),
                      style: TextStyle(
                        fontSize: AppFontSize.listTitle,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.2,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(child: Divider(color: colour, height: 1)),
          ?trailing,
        ],
      ),
    );
  }
}

/// Top bar of each bottom-nav tab: a title (or other [content], e.g. Home's filter chips), then
/// optional actions. No avatar: the profile is the "Ja" tab, down by the thumb (Juxtopposed's
/// Spotify redesign).
class TabHeader extends StatelessWidget {
  const TabHeader({
    super.key,
    this.title,
    this.content,
    this.actions = const [],
  }) : assert(
         (title == null) != (content == null),
         'Pass either a title or content',
       );

  final String? title;
  final Widget? content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      // Same height with or without action icons, so the titles sit at the same spot on every
      // tab.
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
        child: Row(
          children: [
            Expanded(
              child:
                  content ??
                  ScrollingText(
                    context.palette.uppercaseTitles
                        ? title!.toUpperCase()
                        : title!,
                    style: TextStyle(
                      fontSize: AppFontSize.tabTitle,
                      fontWeight: FontWeight.bold,
                      letterSpacing: context.palette.uppercaseTitles
                          ? 1.5
                          : null,
                    ),
                  ),
            ),
            ...actions,
          ],
        ),
      ),
    );
  }
}

/// A dialog asking for one line of text (or a number); pops it, or null on "Anuluj". Owns its
/// text controller, so it's disposed only once the closing animation is over.
class TextInputDialog extends StatefulWidget {
  const TextInputDialog({
    super.key,
    required this.title,
    required this.hint,
    required this.initial,
    this.number = false,
    this.helper,
  });

  final String title;
  final String hint;
  final String initial;
  final bool number;

  /// A line under the field, for what doesn't fit in [hint].
  final String? helper;

  @override
  State<TextInputDialog> createState() => _TextInputDialogState();
}

class _TextInputDialogState extends State<TextInputDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: widget.number ? TextInputType.number : null,
        inputFormatters: widget.number
            ? [FilteringTextInputFormatter.digitsOnly]
            : null,
        decoration: InputDecoration(
          hintText: widget.hint,
          helperText: widget.helper,
          helperMaxLines: 3,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (text) => Navigator.of(context).pop(text),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(l10n.commonSave),
        ),
      ],
    );
  }
}

/// "16 października", with [year] "16 października 2026" — in the app's language.
String dayMonthLabel(DateTime d, {bool year = false}) => year
    ? l10n.dateDayMonthYear(d.day, '${d.month}', d.year)
    : l10n.dateDayMonth(d.day, '${d.month}');

/// "Work in progress :)" for an option that isn't built yet but was asked to be shown.
void showWorkInProgress(BuildContext context) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(l10n.commonWorkInProgress)));

/// Copies a name held down on screen and says so. [text] is the raw name, not the Latin form,
/// version marker or cover credit shown with it: what's copied goes into searches and
/// messages, like a song's sharing text.
void copyName(BuildContext context, String text) {
  final messenger = ScaffoldMessenger.of(context);
  Clipboard.setData(ClipboardData(text: text));
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(l10n.commonCopied(text))));
}

/// A name (a song's title, a playlist's, an album's…) copied by a long press — see [copyName].
class CopyableName extends StatelessWidget {
  const CopyableName({
    super.key,
    required this.text,
    required this.child,
    this.onTap,
  });

  final String text;
  final Widget child;

  /// What a tap does (the players' artist opens its page).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    onLongPress: () => copyName(context, text),
    child: child,
  );
}

/// A question with two answers: whether [yes] was picked ([no] — "Anuluj" by default — and a
/// dialog closed otherwise are not).
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String text,
  required String yes,
  String? no,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(no ?? l10n.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(yes),
          ),
        ],
      ),
    ) ??
    false;

/// One of a few things to pick on a settings screen: the picked one has the accent and a tick.
class ChoiceTile extends StatelessWidget {
  const ChoiceTile({
    super.key,
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ListTile(
      leading: ThemedIcon(icon, color: selected ? palette.accent : null),
      title: Text(label),
      subtitle: ScrollingText(
        subtitle,
        style: TextStyle(color: palette.textSecondary),
      ),
      trailing: selected
          ? ThemedIcon(Icons.check, color: palette.accent)
          : null,
      onTap: onTap,
    );
  }
}
