import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/database/sync_database.dart';
import '../../../../core/sync/providers/sync_providers.dart';
import '../../data/verse_list_repository.dart';

final verseListRepositoryProvider = Provider<VerseListRepository>((ref) {
  return VerseListRepository(
    ref.watch(syncDatabaseProvider),
    ref.watch(deviceIdProvider),
    ref.watch(currentUserIdProvider),
  );
});

final verseListsProvider = StreamProvider<List<VerseList>>(
    (ref) => ref.watch(verseListRepositoryProvider).watchLists());

final verseListCountsProvider = StreamProvider<Map<String, int>>(
    (ref) => ref.watch(verseListRepositoryProvider).watchCounts());

final verseListItemsProvider = StreamProvider.family<List<VerseListItem>, String>(
    (ref, listId) => ref.watch(verseListRepositoryProvider).watchItems(listId));

/// What the lock screen shows. Kept on this device: another phone may want a
/// different list, or none.
class LockScreenVerses {
  /// The chosen list; null, or one that no longer exists, means the first.
  final String? listId;
  final int intervalHours;
  final bool notification;

  const LockScreenVerses({
    this.listId,
    this.intervalHours = 24,
    this.notification = false,
  });

  static const intervals = [1, 6, 24];
}

final lockScreenVersesProvider =
    NotifierProvider<LockScreenVersesNotifier, LockScreenVerses>(
        LockScreenVersesNotifier.new);

class LockScreenVersesNotifier extends Notifier<LockScreenVerses> {
  // Per user: the next person to sign in on this phone has not asked for their
  // verses to be on its lock screen.
  late String _userId;
  String get _list => 'lock_verses_list_$_userId';
  String get _interval => 'lock_verses_interval_hours_$_userId';
  String get _notification => 'lock_verses_notification_$_userId';

  @override
  LockScreenVerses build() {
    _userId = ref.watch(currentUserIdProvider);
    final prefs = ref.read(sharedPreferencesProvider);
    final hours = prefs.getInt(_interval);
    return LockScreenVerses(
      listId: prefs.getString(_list),
      intervalHours: LockScreenVerses.intervals.contains(hours) ? hours! : 24,
      notification: prefs.getBool(_notification) ?? false,
    );
  }

  Future<void> update({
    String? listId,
    int? intervalHours,
    bool? notification,
  }) async {
    state = LockScreenVerses(
      listId: listId ?? state.listId,
      intervalHours: intervalHours ?? state.intervalHours,
      notification: notification ?? state.notification,
    );
    final prefs = ref.read(sharedPreferencesProvider);
    if (state.listId != null) await prefs.setString(_list, state.listId!);
    await prefs.setInt(_interval, state.intervalHours);
    await prefs.setBool(_notification, state.notification);
  }
}

/// The list the lock screen shows: the chosen one, else the first.
VerseList? lockScreenList(List<VerseList> lists, LockScreenVerses settings) =>
    lists.where((l) => l.id == settings.listId).firstOrNull ??
    lists.firstOrNull;
