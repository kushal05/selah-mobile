import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/navigation/routes.dart';
import '../../../../core/services/user_facing_error.dart';
import '../../../../core/theme/theme_colors.dart';
import '../../../../l10n/l10n.dart';
import '../../../../shared/widgets/section_label.dart';
import '../../domain/plan_schedule.dart';
import '../../domain/plan_state.dart';
import '../plan_text.dart';
import '../providers/reading_plan_providers.dart';
import '../widgets/todays_reading_card.dart';

/// Your plans, the ready-made ones, and those you have finished.
class ReadingPlansScreen extends ConsumerWidget {
  const ReadingPlansScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = l10n(context);
    Widget heading(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
          child: SectionLabel(text),
        );
    Widget plan(PlanState s) => ListTile(
          title: Text(s.plan.title),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(planPosition(t, s)),
              if (s.status != PlanStatus.completed) ...[
                const SizedBox(height: 8),
                PlanProgressBar(s),
              ],
            ],
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push(Routes.readingPlanFor(s.plan.id)),
        );

    return Scaffold(
      backgroundColor: context.pageGround,
      appBar: AppBar(
        title: Text(t.readingPlans),
        backgroundColor: context.pageGround,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      body: ref.watch(planStatesProvider).when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text(UserFacingError.forLoad(e))),
            data: (plans) {
              final current = [
                for (final s in plans)
                  if (s.status != PlanStatus.completed) s,
              ];
              final finished = [
                for (final s in plans)
                  if (s.status == PlanStatus.completed) s,
              ];
              return ListView(
                padding: const EdgeInsets.only(bottom: 32),
                children: [
                  if (current.isNotEmpty) ...[
                    heading(t.planYours),
                    for (final s in current) plan(s),
                  ],
                  heading(t.planStartOne),
                  for (final template in PlanTemplate.values)
                    ListTile(
                      leading: const Icon(Icons.menu_book_outlined),
                      title: Text(planTemplateTitle(t, template)),
                      subtitle: Text(t.planDays(template.days)),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () =>
                          context.push(Routes.readingPlanNew(template.key)),
                    ),
                  ListTile(
                    leading: const Icon(Icons.edit_calendar_outlined),
                    title: Text(t.planMakeYourOwn),
                    subtitle: Text(t.planMakeYourOwnHint),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push(Routes.readingPlanNew()),
                  ),
                  if (finished.isNotEmpty) ...[
                    heading(t.planFinishedPlans),
                    for (final s in finished) plan(s),
                  ],
                ],
              );
            },
          ),
    );
  }
}
