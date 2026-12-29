import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'routes.dart';

/// Tells, later, whether the screen of [context] is still the one showing: for
/// moving on after a save without replacing where the user went meanwhile.
///
/// The route alone cannot say so. It stays the current one of its own tab while
/// another tab is showing.
bool Function() whileHere(BuildContext context) {
  final router = GoRouter.of(context);
  final route = ModalRoute.of(context);
  final at = router.state.uri;
  return () => (route?.isCurrent ?? false) && router.state.uri == at;
}

/// Strongly-typed navigation actions
/// Keeps navigation logic out of widgets
class NavActions {
  final GoRouter router;

  NavActions(this.router);

  void openNote(String id) => router.go('/notes/$id');
  void openPrayer(String id) => router.go('/prayers/$id');
  void openPerson(String id) => router.go(Routes.socialPerson(id));
  void openPromise(String id) => router.go('/promises/$id');
  void search() => router.push('/search');
  void back() => router.pop();
}
