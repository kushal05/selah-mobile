import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/database/sync_database.dart';
import '../../../../core/navigation/nav_actions.dart';
import '../../../../core/navigation/routes.dart';
import '../../../../core/services/user_facing_error.dart';
import '../../../../core/sync/providers/sync_providers.dart';
import '../../../../core/theme/theme_colors.dart';
import '../../../../l10n/l10n.dart';
import '../../../../shared/widgets/empty_state.dart';
import '../../../../shared/widgets/sheets/sheets.dart';
import '../../../bible/presentation/version_to_read.dart';
import '../providers/verse_list_providers.dart';
import '../widgets/pick_promises_sheet.dart';

/// One list: its verses in order, to rearrange, remove or add to.
class VerseListScreen extends ConsumerStatefulWidget {
  final String listId;
  const VerseListScreen({super.key, required this.listId});

  @override
  ConsumerState<VerseListScreen> createState() => _VerseListScreenState();
}

class _VerseListScreenState extends ConsumerState<VerseListScreen> {
  /// Ids in the order just dragged to, until the database reports it.
  List<String>? _dragged;

  Future<void> _try(Future<void> Function() change) async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = l10n(context).couldNotUpdateVerseList;
    try {
      await change();
    } catch (_) {
      if (mounted) setState(() => _dragged = null);
      messenger.showSnackBar(SnackBar(
          content: Text(failed), behavior: SnackBarBehavior.floating));
    }
  }

  Future<void> _addPromises() => _try(() async {
        final t = l10n(context);
        final repo = ref.read(verseListRepositoryProvider);
        final items = await repo.getItems(widget.listId);
        final present = {for (final i in items) (i.reference, i.content)};
        final promises = await ref
            .read(promiseRepositoryProvider)
            .getAllPromises(ref.read(currentUserIdProvider));
        final offered = [
          for (final p in promises)
            if (!present.contains((p.reference, p.content))) p,
        ];
        if (!mounted) return;
        if (offered.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(t.noPromisesToAdd),
              behavior: SnackBarBehavior.floating));
          return;
        }
        final chosen = await pickPromises(context, offered);
        if (chosen == null) return;
        await repo.addVerses(widget.listId, [
          for (final p in chosen)
            (
              reference: p.reference,
              content: p.content,
              translation: '',
              promiseId: p.id,
            ),
        ]);
      });

  Future<void> _rename(String current) => _try(() async {
        final t = l10n(context);
        final name = await showInputSheet(context,
            title: t.renameVerseList,
            confirmLabel: t.rename,
            initialValue: current,
            maxLength: 60);
        if (name != null) {
          await ref
              .read(verseListRepositoryProvider)
              .renameList(widget.listId, name);
        }
      });

  Future<void> _delete() => _try(() async {
        final t = l10n(context);
        final router = GoRouter.of(context);
        final stillHere = whileHere(context);
        final sure = await showConfirmSheet(context,
            title: t.deleteVerseList,
            message: t.deleteVerseListMessage,
            confirmLabel: t.actionDelete,
            icon: Icons.delete_outline,
            destructive: true);
        if (!sure) return;
        await ref.read(verseListRepositoryProvider).deleteList(widget.listId);
        if (stillHere()) router.pop();
      });

  Future<void> _open(VerseListItem item) async {
    final version = await versionToRead(context, ref);
    if (version == null || !mounted) return;
    context.push(Uri(
      path: Routes.bibleChapter,
      queryParameters: {
        'bookId': '${item.bookId}',
        'chapter': '${item.chapter}',
        'translation': version,
        if (item.verseStart != null) 'verse': '${item.verseStart}',
      },
    ).toString());
  }

  @override
  Widget build(BuildContext context) {
    final t = l10n(context);
    final name = ref
            .watch(verseListsProvider)
            .valueOrNull
            ?.where((l) => l.id == widget.listId)
            .firstOrNull
            ?.name ??
        '';
    final provider = verseListItemsProvider(widget.listId);
    ref.listen(provider, (_, _) => setState(() => _dragged = null));

    return Scaffold(
      backgroundColor: context.pageGround,
      appBar: AppBar(
        title: Text(name),
        backgroundColor: context.pageGround,
        elevation: 0,
        scrolledUnderElevation: 0,
        actions: [
          IconButton(
            tooltip: t.addFromPromises,
            icon: const Icon(Icons.bookmark_add_outlined),
            onPressed: _addPromises,
          ),
          PopupMenuButton<VoidCallback>(
            tooltip: t.moreOptions,
            onSelected: (action) => action(),
            itemBuilder: (_) => [
              PopupMenuItem(value: () => _rename(name), child: Text(t.rename)),
              PopupMenuItem(value: _delete, child: Text(t.actionDelete)),
            ],
          ),
        ],
      ),
      body: ref.watch(provider).when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text(UserFacingError.forLoad(e))),
            data: (stored) {
              if (stored.isEmpty) {
                return EmptyState(
                  icon: Icons.format_quote,
                  title: t.verseListEmptyTitle,
                  message: t.verseListEmptyMessage,
                  actionLabel: t.addFromPromises,
                  onAction: _addPromises,
                );
              }
              final byId = {for (final i in stored) i.id: i};
              final items = [
                for (final id in _dragged ?? byId.keys)
                  if (byId[id] != null) byId[id]!,
              ];
              return ReorderableListView.builder(
                buildDefaultDragHandles: false,
                padding: const EdgeInsets.only(bottom: 24),
                itemCount: items.length,
                onReorderItem: (from, to) {
                  final ids = [for (final i in items) i.id];
                  ids.insert(to, ids.removeAt(from));
                  setState(() => _dragged = ids);
                  _try(() => ref
                      .read(verseListRepositoryProvider)
                      .reorder(widget.listId, ids));
                },
                itemBuilder: (_, i) => _row(items[i], i),
              );
            },
          ),
    );
  }

  Widget _row(VerseListItem item, int index) {
    final t = l10n(context);
    return Material(
      key: ValueKey(item.id),
      color: Colors.transparent,
      child: ListTile(
        title: Text([
          item.reference,
          if (item.translation.isNotEmpty) item.translation,
        ].join(' · ')),
        subtitle: Text(item.content,
            maxLines: 3, overflow: TextOverflow.ellipsis),
        onTap: item.bookId == null ? null : () => _open(item),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: t.remove,
              icon: const Icon(Icons.close, size: 20),
              onPressed: () => _try(() =>
                  ref.read(verseListRepositoryProvider).removeItem(item.id)),
            ),
            ReorderableDragStartListener(
              index: index,
              child: const SizedBox(
                  width: 44, height: 44, child: Icon(Icons.drag_handle)),
            ),
          ],
        ),
      ),
    );
  }
}
