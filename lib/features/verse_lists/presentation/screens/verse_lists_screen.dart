import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/navigation/routes.dart';
import '../../../../core/services/user_facing_error.dart';
import '../../../../core/theme/theme_colors.dart';
import '../../../../l10n/l10n.dart';
import '../../../../shared/widgets/empty_state.dart';
import '../providers/verse_list_providers.dart';
import '../widgets/add_to_list_sheet.dart';

/// Every verse list, with how many verses each holds.
class VerseListsScreen extends ConsumerWidget {
  const VerseListsScreen({super.key});

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final router = GoRouter.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final failed = l10n(context).couldNotUpdateVerseList;
    try {
      final list = await createVerseList(context, ref);
      if (list != null) router.push(Routes.verseListFor(list.id));
    } catch (_) {
      messenger.showSnackBar(SnackBar(
          content: Text(failed), behavior: SnackBarBehavior.floating));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = l10n(context);
    final counts = ref.watch(verseListCountsProvider).valueOrNull ?? const {};
    return Scaffold(
      backgroundColor: context.pageGround,
      appBar: AppBar(
        title: Text(t.verseLists),
        backgroundColor: context.pageGround,
        elevation: 0,
        scrolledUnderElevation: 0,
        actions: [
          IconButton(
            tooltip: t.lockScreenVerses,
            icon: const Icon(Icons.screen_lock_portrait_outlined),
            onPressed: () => context.push(Routes.lockScreenVerses),
          ),
          IconButton(
            tooltip: t.newVerseList,
            icon: const Icon(Icons.add),
            onPressed: () => _create(context, ref),
          ),
        ],
      ),
      body: ref.watch(verseListsProvider).when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text(UserFacingError.forLoad(e))),
            data: (lists) => lists.isEmpty
                ? EmptyState(
                    icon: Icons.format_list_bulleted,
                    title: t.verseListsEmptyTitle,
                    message: t.verseListsEmptyMessage,
                    actionLabel: t.newVerseList,
                    onAction: () => _create(context, ref),
                  )
                : ListView(
                    children: [
                      for (final list in lists)
                        ListTile(
                          leading: const Icon(Icons.format_list_bulleted),
                          title: Text(list.name),
                          subtitle:
                              Text(t.verseListCount(counts[list.id] ?? 0)),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () =>
                              context.push(Routes.verseListFor(list.id)),
                        ),
                    ],
                  ),
          ),
    );
  }
}
