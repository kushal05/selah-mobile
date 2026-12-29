import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../l10n/l10n.dart';
import '../../../../shared/widgets/sheets/sheets.dart';
import '../../data/verse_list_repository.dart';
import '../providers/verse_list_providers.dart';

/// Asks for a name and creates a list. Returns its id and name, or null.
Future<({String id, String name})?> createVerseList(
    BuildContext context, WidgetRef ref) async {
  final t = l10n(context);
  final name = await showInputSheet(
    context,
    title: t.newVerseList,
    confirmLabel: t.create,
    icon: Icons.playlist_add,
    hint: t.name,
    maxLength: 60,
  );
  if (name == null || !context.mounted) return null;
  final id = await ref.read(verseListRepositoryProvider).createList(name);
  return (id: id, name: name);
}

/// "Add to list" in the reader: pick a list, or make one, and add [verse].
Future<void> addVerseToList(
    BuildContext context, WidgetRef ref, NewVerse verse) async {
  const newList = '';
  final t = l10n(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    final repo = ref.read(verseListRepositoryProvider);
    final lists = await repo.watchLists().first;
    if (!context.mounted) return;

    ({String id, String name})? target;
    if (lists.isEmpty) {
      target = await createVerseList(context, ref);
    } else {
      final id = await showListSheet<String>(
        context,
        title: t.addToList,
        subtitle: verse.reference,
        icon: Icons.playlist_add,
        items: [
          SheetListItem(value: newList, label: t.newVerseList, icon: Icons.add),
          for (final l in lists) SheetListItem(value: l.id, label: l.name),
        ],
      );
      if (id == null || !context.mounted) return;
      target = id == newList
          ? await createVerseList(context, ref)
          : (id: id, name: lists.firstWhere((l) => l.id == id).name);
    }
    if (target == null) return;

    final added = await repo.addVerses(target.id, [verse]);
    messenger.showSnackBar(SnackBar(
      content: Text(added == 0
          ? t.alreadyInVerseList(target.name)
          : t.addedToVerseList(target.name)),
      behavior: SnackBarBehavior.floating,
    ));
  } catch (_) {
    messenger.showSnackBar(SnackBar(
      content: Text(t.couldNotUpdateVerseList),
      behavior: SnackBarBehavior.floating,
    ));
  }
}
