import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/navigation/nav_actions.dart';
import '../../../../core/navigation/routes.dart';
import '../../../../core/services/user_facing_error.dart';
import '../../../../core/sync/providers/sync_providers.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/theme_colors.dart';
import '../../../../l10n/l10n.dart';
import '../../../../shared/utils/date_format.dart';
import '../../../../shared/widgets/section_label.dart';
import '../../../../shared/widgets/sheets/sheets.dart';
import '../../domain/plan_schedule.dart';
import '../../domain/plan_state.dart';
import '../plan_text.dart';
import '../providers/reading_plan_providers.dart';
import '../widgets/todays_reading_card.dart';

/// One plan: missed days first, then today, what is coming and what is done.
class ReadingPlanScreen extends ConsumerWidget {
  final String planId;
  const ReadingPlanScreen({super.key, required this.planId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = l10n(context);
    final state = ref.watch(planStateProvider(planId));
    if (state == null) {
      final plans = ref.watch(planStatesProvider);
      return Scaffold(
        backgroundColor: context.pageGround,
        appBar: AppBar(backgroundColor: context.pageGround),
        body: Center(
          child: plans.hasError
              ? Text(UserFacingError.forLoad(plans.error))
              : plans.isLoading
                  ? const CircularProgressIndicator()
                  : Text(t.planGone),
        ),
      );
    }

    final active = state.status == PlanStatus.active;
    final today = state.todayNumber;
    final missed = <int>[], coming = <int>[], done = <int>[];
    for (var d = 1; d <= state.schedule.length; d++) {
      if (active && d == today) continue;
      (state.isDayDone(d)
              ? done
              : active && d < today
                  ? missed
                  : coming)
          .add(d);
    }

    Widget heading(String text) => SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
            child: SectionLabel(text),
          ),
        );
    List<Widget> section(String text, List<int> days) => [
          if (days.isNotEmpty) ...[
            heading(text),
            SliverList.builder(
              itemCount: days.length,
              itemBuilder: (_, i) => _DayTile(state, days[i]),
            ),
          ],
        ];

    return Scaffold(
      backgroundColor: context.pageGround,
      appBar: AppBar(
        title: Text(state.plan.title),
        backgroundColor: context.pageGround,
        elevation: 0,
        scrolledUnderElevation: 0,
        actions: [_menu(context, ref, state)],
      ),
      body: CustomScrollView(slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          sliver: SliverList.list(children: [
            Text(planPosition(t, state),
                style: TextStyle(fontSize: 14, color: context.mutedText)),
            const SizedBox(height: AppTheme.spacing8),
            PlanProgressBar(state),
            if (state.status == PlanStatus.paused) ...[
              const SizedBox(height: AppTheme.spacing16),
              FilledButton(
                onPressed: () => _resume(context, ref, state),
                child: Text(t.planResume),
              ),
            ],
            if (state.status == PlanStatus.completed) ...[
              const SizedBox(height: AppTheme.spacing16),
              FilledButton(
                onPressed: () => restartPlan(context, ref, state),
                child: Text(t.planReadAgain),
              ),
            ],
            if (missed.isNotEmpty) ...[
              const SizedBox(height: AppTheme.spacing16),
              _missedCard(context, ref, state),
            ],
          ]),
        ),
        ...section(t.planMissed, missed),
        if (active && today >= 1 && today <= state.schedule.length) ...[
          heading(t.today),
          SliverList.list(children: [
            for (final key in state.readingsOf(today))
              _ReadingTile(state, key),
          ]),
        ],
        ...section(active ? t.planComingUp : t.planStillToRead, coming),
        ...section(t.planReadDays, done),
        const SliverPadding(padding: EdgeInsets.only(bottom: 32)),
      ]),
    );
  }

  Widget _missedCard(BuildContext context, WidgetRef ref, PlanState state) {
    final t = l10n(context);
    return Container(
      padding: const EdgeInsets.all(AppTheme.spacing16),
      decoration: BoxDecoration(
        color: context.cardSurface,
        borderRadius: AppTheme.borderRadiusLG,
        border: Border.all(color: context.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t.planMissedCount(state.missed.length),
              style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: AppTheme.spacing4),
          Text(t.planMissedHint,
              style: TextStyle(
                  fontSize: 14, height: 1.4, color: context.mutedText)),
          const SizedBox(height: AppTheme.spacing12),
          Wrap(
            spacing: AppTheme.spacing8,
            runSpacing: AppTheme.spacing8,
            children: [
              FilledButton(
                onPressed: () =>
                    openPlanReading(context, ref, state, state.missed.first),
                child: Text(t.planCatchUp),
              ),
              OutlinedButton(
                onPressed: () => tryPlanChange(
                    context,
                    () => ref
                        .read(readingPlanRepositoryProvider)
                        .moveTo(planId, state.movedStartDay)),
                child: Text(t.planMoveSchedule),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _menu(BuildContext context, WidgetRef ref, PlanState state) {
    final t = l10n(context);
    final repo = ref.read(readingPlanRepositoryProvider);
    final reminder = ref.watch(planRemindersProvider)[planId];
    return PopupMenuButton<VoidCallback>(
      tooltip: t.moreOptions,
      onSelected: (action) => action(),
      itemBuilder: (menu) => [
        if (state.status == PlanStatus.active) ...[
          PopupMenuItem(
            value: () => _remind(context, ref, reminder),
            child: Text(reminder == null
                ? t.planRemindMe
                : t.planReminderAt(reminder.format(menu))),
          ),
          if (reminder != null)
            PopupMenuItem(
              value: () =>
                  ref.read(planRemindersProvider.notifier).set(planId, null),
              child: Text(t.planReminderOff),
            ),
          PopupMenuItem(
            value: () => tryPlanChange(context, () => repo.pause(planId)),
            child: Text(t.planPause),
          ),
        ],
        PopupMenuItem(
          value: () => tryPlanChange(context, () async {
            final router = GoRouter.of(context);
            final stillHere = whileHere(context);
            final sure = await showConfirmSheet(context,
                title: t.planDelete,
                message: t.planDeleteMessage,
                confirmLabel: t.actionDelete,
                icon: Icons.delete_outline,
                destructive: true);
            if (!sure) return;
            await repo.delete(planId);
            if (stillHere()) router.pop();
          }),
          child: Text(t.actionDelete),
        ),
      ],
    );
  }

  Future<void> _resume(BuildContext context, WidgetRef ref, PlanState state) =>
      tryPlanChange(context,
          () => ref.read(readingPlanRepositoryProvider).resume(state));

  Future<void> _remind(
      BuildContext context, WidgetRef ref, TimeOfDay? current) async {
    final messenger = ScaffoldMessenger.of(context);
    final denied = l10n(context).planReminderDenied;
    final notifier = ref.read(planRemindersProvider.notifier);
    final notifications = ref.read(notificationServiceProvider);
    final time = await showTimePicker(
        context: context,
        initialTime: current ?? const TimeOfDay(hour: 7, minute: 0));
    if (time == null) return;
    if (!await notifications.requestPermission()) {
      messenger.showSnackBar(SnackBar(
          content: Text(denied), behavior: SnackBarBehavior.floating));
      return;
    }
    await notifier.set(planId, time);
  }
}

/// A second tap while the first is saving would start a second plan.
var _restarting = false;

/// Starts the same plan again from today, with the reminder it had; the
/// finished one is kept.
Future<void> restartPlan(
    BuildContext context, WidgetRef ref, PlanState state) async {
  if (_restarting) return;
  _restarting = true;
  try {
    await tryPlanChange(context, () async {
      final router = GoRouter.of(context);
      final stillHere = whileHere(context);
      final reminders = ref.read(planRemindersProvider.notifier);
      final time = ref.read(planRemindersProvider)[state.plan.id];
      final id = await ref.read(readingPlanRepositoryProvider).start(
            title: state.plan.title,
            schedule: state.schedule,
            startDay: ref.read(todayProvider),
            templateKey: state.plan.templateKey,
          );
      if (time != null) {
        await reminders.set(id, time);
        await reminders.set(state.plan.id, null);
      }
      // go: back from the new one leads to the plans, not the finished one.
      // Not if they went elsewhere meanwhile.
      if (stillHere()) router.go(Routes.readingPlanFor(id));
    });
  } finally {
    _restarting = false;
  }
}

Future<void> _tick(BuildContext context, WidgetRef ref, PlanState state,
        List<ReadingKey> keys, bool read) =>
    tryPlanChange(context, () async {
      final router = GoRouter.of(context);
      final stillHere = whileHere(context);
      final result = await markReadings(ref, state.plan.id, keys, read: read);
      if (read && result.planDone && stillHere()) {
        router.push(Routes.readingPlanCompleteFor(state.plan.id));
      }
    });

/// A whole day: tap to read it, tick to mark all of it.
class _DayTile extends ConsumerWidget {
  final PlanState state;
  final int day;
  const _DayTile(this.state, this.day);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = l10n(context);
    final readings = describeReadings(state.schedule.days[day - 1]);
    // A paused or finished plan has no dates to keep to.
    final dated = state.status == PlanStatus.active;
    return ListTile(
      leading: Checkbox(
        value: state.isDayDone(day),
        semanticLabel: t.planMarkReadings(readings),
        onChanged: (on) =>
            _tick(context, ref, state, state.readingsOf(day), on!),
      ),
      title: Text(readings),
      subtitle: Text([
        t.planDay(day),
        if (dated) formatShortDate(state.dateOf(day)),
      ].join(' · ')),
      onTap: () => openPlanReading(context, ref, state,
          state.nextUnread(day) ?? (day: day, index: 0)),
    );
  }
}

/// One of today's readings.
class _ReadingTile extends ConsumerWidget {
  final PlanState state;
  final ReadingKey reading;
  const _ReadingTile(this.state, this.reading);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = describeReadings([state.reading(reading)]);
    return ListTile(
      leading: Checkbox(
        value: state.isRead(reading.day, reading.index),
        semanticLabel: l10n(context).planMarkReadings(name),
        onChanged: (on) => _tick(context, ref, state, [reading], on!),
      ),
      title: Text(name),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => openPlanReading(context, ref, state, reading),
    );
  }
}
