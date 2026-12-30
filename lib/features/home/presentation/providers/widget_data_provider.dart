import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/sync/providers/sync_providers.dart';
import '../../../bible/presentation/providers/bible_providers.dart';
import '../../../prayers/presentation/providers/pray_today_provider.dart';
import '../../../verse_lists/presentation/providers/verse_list_providers.dart';
import '../../data/services/widget_data_publisher.dart';

/// Read when publishing rather than watched, so editing a list does not rebuild
/// the publisher.
Future<LockVerses> _lockVerses(Ref ref) async {
  final repo = ref.read(verseListRepositoryProvider);
  final settings = ref.read(lockScreenVersesProvider);
  final list = lockScreenList(await repo.watchLists().first, settings);
  if (list == null) {
    return LockVerses(
        listName: '',
        intervalHours: settings.intervalHours,
        notification: false,
        verses: const [],
        style: settings.style);
  }
  return LockVerses(
    listName: list.name,
    intervalHours: settings.intervalHours,
    notification: settings.notification,
    style: settings.style,
    verses: await repo.getItems(list.id),
    version: await loadDefaultBibleVersion(ref.read),
  );
}

/// Publishes home-screen widget data. Callers depend only on this provider so
/// the storage backend stays a one-file concern.
final widgetDataPublisherProvider = Provider<WidgetDataPublisher>((ref) {
  return WidgetDataPublisher(
    noteRepo: ref.watch(noteRepositoryProvider),
    noteBlockRepo: ref.watch(noteBlockRepositoryProvider),
    prayerRepo: ref.watch(prayerRepositoryProvider),
    prayTodayService: ref.watch(prayTodayServiceProvider),
    lockVerses: () => _lockVerses(ref),
  );
});
