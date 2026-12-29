import '../services/deep_link_service.dart';
import '../services/home_widget_service.dart';
import 'routes.dart';

/// Links into the app from outside: widget taps and web links.
///
/// Android gives each one to the app twice, to a plugin and to the router, in
/// either order; the link that launched the app can come a third time. All of
/// them go through [open], so one tap has one destination.
abstract final class ExternalLinks {
  static ({Uri link, String to, DateTime at, Set<bool> by})? _last;

  /// The in-app path [link] opens, or null if it is not one of ours.
  /// [toRouter] tells the router's delivery from a plugin's.
  ///
  /// A repeat gets the same path, which leaves an open reader as it is. Tapping
  /// the link again later gets a new one, which opens it again.
  static String? open(Uri link, {required bool toRouter}) {
    final path =
        HomeWidgetService.widgetUriToAppPath(link) ??
            DeepLinkService.uriToAppPath(link);
    if (path == null) return null;
    final now = DateTime.now();
    final last = _last;
    // The other delivery can take seconds while the app is starting. The same
    // one twice, a second apart, is the user tapping again.
    final repeat = last != null &&
        last.link == link &&
        now.difference(last.at) <
            Duration(seconds: last.by.contains(toRouter) ? 1 : 5);
    final to = repeat ? last.to : Routes.freshLink(path);
    _last = (
      link: link,
      to: to,
      at: now,
      by: {if (repeat) ...last.by, toRouter},
    );
    return to;
  }
}
