import 'package:flutter/widgets.dart';

/// Above the full player: a screen opened from it (an artist's page, an album) goes into the
/// tab under it after the player closes, so the mini player and the bottom bar stay with it
/// (the reference app does the same) — pushed over the player it covered the mini player.
class PlayerNavigation extends InheritedWidget {
  const PlayerNavigation({super.key, required this.open, required super.child});

  /// Closes the full player and pushes the route in the tab shown.
  final Future<void> Function(Route<void> route) open;

  /// [route] in the tab under the full player when [context] is inside it, else on
  /// [context]'s own navigator.
  static Future<void> push(BuildContext context, Route<void> route) {
    final navigation = context
        .getInheritedWidgetOfExactType<PlayerNavigation>();
    return navigation == null
        ? Navigator.of(context).push(route)
        : navigation.open(route);
  }

  @override
  bool updateShouldNotify(PlayerNavigation oldWidget) => false;
}
