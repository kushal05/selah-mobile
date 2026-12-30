import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/navigation/routes.dart';
import 'providers/bible_providers.dart';

/// The version to open a chapter in. With none installed it opens where one can
/// be downloaded instead, and returns null; also if [context] is gone.
Future<String?> versionToRead(BuildContext context, WidgetRef ref) async {
  // Not ref.read, which throws if the screen is left while the list loads.
  final version = await loadDefaultBibleVersion(
      ProviderScope.containerOf(context, listen: false).read);
  if (!context.mounted) return null;
  if (ref.read(bibleTranslationsProvider).isNotEmpty) return version;
  // The versions screen adds to a Bible that is there; the tab's first page
  // downloads the first one.
  if (ref.read(bibleDatabaseServiceProvider).isOpen) {
    context.push(Routes.bibleVersions);
  } else {
    context.go(Routes.bible);
  }
  return null;
}
