import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/navigation/nav_actions.dart';
import '../../../../core/navigation/routes.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../l10n/l10n.dart';
import '../../domain/plan_schedule.dart';
import '../../domain/plan_state.dart';
import '../plan_text.dart';
import '../providers/reading_plan_providers.dart';

/// Under a plan's reading: mark it read, then on to the day's next one.
class PlanReadingFooter extends ConsumerStatefulWidget {
  final PlanReadingRef reading;

  /// The chapter on screen; the footer shows only on the reading's own.
  final int bookId;
  final int chapter;
  final void Function(PlanReadingRef next, PlanReading at) onNext;

  const PlanReadingFooter({
    super.key,
    required this.reading,
    required this.bookId,
    required this.chapter,
    required this.onNext,
  });

  @override
  ConsumerState<PlanReadingFooter> createState() => _PlanReadingFooterState();
}

class _PlanReadingFooterState extends ConsumerState<PlanReadingFooter> {
  PlanReadingRef get reading => widget.reading;

  /// What the button does, and until when it is too new to be what a tap meant:
  /// the second of a double tap on "Mark as read" would leave the page.
  (ReadingKey, String)? _shown;
  Timer? _new;

  @override
  void dispose() {
    _new?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(planStateProvider(reading.planId));
    final key = reading.key;
    if (state == null ||
        key.day < 1 ||
        key.day > state.schedule.length ||
        key.index < 0 ||
        key.index >= state.schedule.days[key.day - 1].length ||
        state.reading(key) != (bookId: widget.bookId, chapter: widget.chapter)) {
      return const SizedBox.shrink();
    }
    final t = l10n(context);
    final theme = Theme.of(context);
    final read = state.isRead(key.day, key.index);
    final next = state.nextUnread(key.day);

    final (label, icon, action) = !read
        ? (t.planMarkAsRead, Icons.check, _mark)
        : next != null
            ? (
                t.planNextReading(describeReadings([state.reading(next)])),
                Icons.arrow_forward,
                () => widget.onNext((planId: reading.planId, key: next),
                    state.reading(next)),
              )
            // Back to wherever the reading was opened from: the plan, or home.
            // Opening the plan here would put it on the stack twice.
            : (t.done, Icons.check, () {
                context.canPop()
                    ? context.pop()
                    : context.go(Routes.readingPlanFor(reading.planId));
              });

    if (_shown != (key, label)) {
      _new?.cancel();
      if (_shown != null) {
        _new = Timer(const Duration(milliseconds: 500), () {});
      }
      _shown = (key, label);
    }

    return Padding(
      padding: const EdgeInsets.only(top: AppTheme.spacing24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            read && next == null
                ? t.planDayDone(key.day)
                : '${state.plan.title} · ${t.planDayOf(key.day, state.schedule.length)}',
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 13, color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: AppTheme.spacing12),
          FilledButton.icon(
              onPressed: () {
                if (!(_new?.isActive ?? false)) action();
              },
              icon: Icon(icon),
              label: Text(label)),
        ],
      ),
    );
  }

  Future<void> _mark() =>
      tryPlanChange(context, () async {
        final router = GoRouter.of(context);
        final stillHere = whileHere(context);
        final result = await markReadings(ref, reading.planId, [reading.key],
            read: true);
        // Not if they went back meanwhile: it would replace that screen.
        if (result.planDone && stillHere()) {
          router.pushReplacement(Routes.readingPlanCompleteFor(reading.planId));
        }
      });
}
