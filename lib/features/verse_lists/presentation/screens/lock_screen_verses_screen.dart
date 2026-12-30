import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/navigation/routes.dart';
import '../../../../core/sync/providers/sync_providers.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/theme_colors.dart';
import '../../../../l10n/l10n.dart';
import '../../../../shared/widgets/sheets/sheets.dart';
import '../providers/verse_list_providers.dart';

/// Settings → Lock screen verses: which list, how often it moves on, and
/// whether it also shows as a notification.
class LockScreenVersesScreen extends ConsumerWidget {
  const LockScreenVersesScreen({super.key});

  static String _label(AppLocalizations t, int hours) => switch (hours) {
        1 => t.everyHour,
        6 => t.everySixHours,
        _ => t.everyDay,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = l10n(context);
    final settings = ref.watch(lockScreenVersesProvider);
    final notifier = ref.read(lockScreenVersesProvider.notifier);
    final lists = ref.watch(verseListsProvider).valueOrNull ?? const [];
    final shown = lockScreenList(lists, settings);

    Future<void> toggleNotification(bool on) async {
      final messenger = ScaffoldMessenger.of(context);
      if (on &&
          !await ref.read(notificationServiceProvider).requestPermission()) {
        messenger.showSnackBar(SnackBar(
            content: Text(t.lockScreenNotificationDenied),
            behavior: SnackBarBehavior.floating));
        return;
      }
      await notifier.update(notification: on);
    }

    return Scaffold(
      backgroundColor: context.pageGround,
      appBar: AppBar(
        title: Text(t.lockScreenVerses),
        backgroundColor: context.pageGround,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing8),
        children: [
          ListTile(
            leading: const Icon(Icons.format_list_bulleted),
            title: Text(t.lockScreenList),
            subtitle: Text(shown?.name ?? t.lockScreenNeedsList),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              if (lists.isEmpty) {
                context.push(Routes.verseLists);
                return;
              }
              final id = await showListSheet<String>(context,
                  title: t.lockScreenList,
                  selected: shown?.id,
                  items: [
                    for (final l in lists)
                      SheetListItem(value: l.id, label: l.name),
                  ]);
              if (id != null) await notifier.update(listId: id);
            },
          ),
          ListTile(
            leading: const Icon(Icons.schedule),
            title: Text(t.lockScreenInterval),
            subtitle: Text(_label(t, settings.intervalHours)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final hours = await showListSheet<int>(context,
                  title: t.lockScreenInterval,
                  selected: settings.intervalHours,
                  items: [
                    for (final h in LockScreenVerses.intervals)
                      SheetListItem(value: h, label: _label(t, h)),
                  ]);
              if (hours != null) await notifier.update(intervalHours: hours);
            },
          ),
          if (Platform.isIOS)
            _note(context, t.lockScreenIosNote)
          else ...[
            SwitchListTile(
              secondary: const Icon(Icons.notifications_none),
              title: Text(t.lockScreenNotification),
              subtitle: Text(t.lockScreenNotificationSubtitle),
              value: settings.notification,
              onChanged: shown == null && !settings.notification
                  ? null
                  : toggleNotification,
            ),
            ListTile(
              leading: const Icon(Icons.palette_outlined),
              title: Text(t.widgetAppearance),
              subtitle: Text(t.widgetAppearanceSubtitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(Routes.verseWidgetAppearance),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
              child: Text(t.lockScreenWidgetTitle,
                  style: Theme.of(context).textTheme.titleSmall),
            ),
            for (final step in [
              t.lockScreenWidgetHome,
              t.lockScreenWidgetEdit,
              t.lockScreenWidgetPixel,
              t.lockScreenWidgetSamsung,
              t.lockScreenWidgetOther,
            ])
              _note(context, step),
          ],
        ],
      ),
    );
  }

  Widget _note(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Text(text,
            style: TextStyle(
                fontSize: 14, height: 1.4, color: context.mutedText)),
      );
}
