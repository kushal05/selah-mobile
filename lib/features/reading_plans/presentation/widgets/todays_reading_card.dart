import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/navigation/routes.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/theme_colors.dart';
import '../../../../l10n/l10n.dart';
import '../../domain/plan_schedule.dart';
import '../../domain/plan_state.dart';
import '../plan_text.dart';
import '../providers/reading_plan_providers.dart';

/// Home: what each plan being followed asks for today.
class TodaysReadingCard extends ConsumerWidget {
  const TodaysReadingCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n(context).planTodaysReading,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.8),
          ),
        ),
        for (final state in ref.watch(activePlansProvider)) ...[
          const SizedBox(height: AppTheme.spacing12),
          _PlanCard(state),
        ],
      ],
    );
  }
}

class _PlanCard extends ConsumerWidget {
  final PlanState state;
  const _PlanCard(this.state);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = l10n(context);
    final day = state.todayNumber;
    final hasToday = day <= state.schedule.length;
    final todayDone = !hasToday || state.isDayDone(day);
    // Today first; once that is done, whatever was missed.
    final next = hasToday && !todayDone
        ? state.nextUnread(day)
        : state.missed.firstOrNull;
    final muted = TextStyle(fontSize: 13, color: context.mutedText);

    return Material(
      color: context.cardSurface,
      shape: RoundedRectangleBorder(
        borderRadius: AppTheme.borderRadiusLG,
        side: BorderSide(color: context.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push(Routes.readingPlanFor(state.plan.id)),
        child: Padding(
          padding: const EdgeInsets.all(AppTheme.spacing16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${state.plan.title} · ${planPosition(t, state)}',
                  style: muted),
              const SizedBox(height: AppTheme.spacing4),
              Text(
                next != null
                    ? describeReadings(
                        state.schedule.days[next.day - 1])
                    : t.planDoneForToday,
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              if (state.missed.isNotEmpty) ...[
                const SizedBox(height: AppTheme.spacing4),
                Text(t.planMissedCount(state.missed.length), style: muted),
              ],
              const SizedBox(height: AppTheme.spacing12),
              PlanProgressBar(state),
              if (next != null) ...[
                const SizedBox(height: AppTheme.spacing12),
                FilledButton(
                  onPressed: () => openPlanReading(context, ref, state, next),
                  child: Text(t.planRead),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class PlanProgressBar extends StatelessWidget {
  final PlanState state;
  const PlanProgressBar(this.state, {super.key});

  @override
  Widget build(BuildContext context) => LinearProgressIndicator(
        value: state.progress,
        minHeight: 6,
        borderRadius: BorderRadius.circular(3),
        semanticsLabel: l10n(context).planProgress,
        backgroundColor: context.subtleFill,
        color: AppTheme.bibleGreen,
      );
}
