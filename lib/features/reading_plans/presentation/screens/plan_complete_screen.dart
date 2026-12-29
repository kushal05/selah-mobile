import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/navigation/routes.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/theme_colors.dart';
import '../../../../l10n/l10n.dart';
import '../../domain/plan_state.dart';
import '../providers/reading_plan_providers.dart';
import 'reading_plan_screen.dart';

/// Shown once, when the last reading of a plan is marked.
class PlanCompleteScreen extends ConsumerWidget {
  final String planId;
  const PlanCompleteScreen({super.key, required this.planId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = l10n(context);
    final PlanState? state = ref.watch(planStateProvider(planId));
    return Scaffold(
      backgroundColor: context.pageGround,
      appBar: AppBar(backgroundColor: context.pageGround, elevation: 0),
      body: state == null
          ? const SizedBox.shrink()
          : Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(AppTheme.spacing24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.check_circle_outline,
                        size: 72, color: AppTheme.bibleGreen),
                    const SizedBox(height: AppTheme.spacing16),
                    Text(t.planCompleteTitle,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineSmall),
                    const SizedBox(height: AppTheme.spacing8),
                    Text(
                      t.planCompleteMessage(
                          state.schedule.readingCount, state.plan.title),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 16, height: 1.4, color: context.mutedText),
                    ),
                    const SizedBox(height: AppTheme.spacing24),
                    FilledButton(
                      // go, not push: the plan and the list are under this.
                      onPressed: () => context.go(Routes.readingPlans),
                      child: Text(t.planChooseAnother),
                    ),
                    TextButton(
                      onPressed: () => restartPlan(context, ref, state),
                      child: Text(t.planReadAgain),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
