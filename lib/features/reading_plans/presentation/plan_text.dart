import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/navigation/routes.dart';
import '../../../l10n/l10n.dart';
import '../../../shared/utils/date_format.dart';
import '../../bible/presentation/version_to_read.dart';
import '../domain/plan_schedule.dart';
import '../domain/plan_state.dart';

String planTemplateTitle(AppLocalizations t, PlanTemplate template) =>
    switch (template) {
      PlanTemplate.bibleYear => t.planBibleYear,
      PlanTemplate.oldNewYear => t.planOldNewYear,
      PlanTemplate.mcheyne => t.planMcheyne,
      PlanTemplate.horner => t.planHorner,
      PlanTemplate.newTestament90 => t.planNewTestament90,
      PlanTemplate.gospels30 => t.planGospels30,
      PlanTemplate.psalms60 => t.planPsalms60,
      PlanTemplate.proverbs31 => t.planProverbs31,
    };

/// What a ready-made plan is like, where its name does not say.
String? planTemplateHint(AppLocalizations t, PlanTemplate template) =>
    switch (template) {
      PlanTemplate.mcheyne => t.planMcheyneHint,
      PlanTemplate.horner => t.planHornerHint,
      _ => null,
    };

/// "Day 12 of 365", or what stands in for it.
String planPosition(AppLocalizations t, PlanState s) => switch (s.status) {
      PlanStatus.completed => t.planFinished,
      PlanStatus.paused => t.planPaused,
      PlanStatus.active when s.todayNumber < 1 =>
        t.planStartsOn(formatShortDate(s.dateOf(1))),
      PlanStatus.active => t.planDayOf(
          s.todayNumber.clamp(1, s.schedule.length), s.schedule.length),
    };

/// A second tap while the first is still opening would open the reader twice.
var _opening = false;

/// Opens [key] in the reader, in the version the user reads.
Future<void> openPlanReading(BuildContext context, WidgetRef ref,
    PlanState state, ReadingKey key) async {
  if (_opening) return;
  _opening = true;
  try {
    final at = state.reading(key);
    final version = await versionToRead(context, ref);
    if (version == null || !context.mounted) return;
    context.push(Uri(path: Routes.bibleChapter, queryParameters: {
      'bookId': '${at.bookId}',
      'chapter': '${at.chapter}',
      'translation': version,
      if (at.from != null) 'verse': '${at.from}',
      'plan': state.plan.id,
      'planDay': '${key.day}',
      'planReading': '${key.index}',
    }).toString());
    // Until the reader covers the button, it can still be tapped.
    await WidgetsBinding.instance.endOfFrame;
  } finally {
    _opening = false;
  }
}

/// Runs [change]; if it fails, says so.
Future<void> tryPlanChange(
    BuildContext context, Future<void> Function() change) async {
  final messenger = ScaffoldMessenger.of(context);
  final failed = l10n(context).couldNotUpdatePlan;
  try {
    await change();
  } catch (e) {
    debugPrint('Reading plan change failed: $e');
    messenger.showSnackBar(
        SnackBar(content: Text(failed), behavior: SnackBarBehavior.floating));
  }
}
