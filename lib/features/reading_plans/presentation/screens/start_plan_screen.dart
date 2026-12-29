import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/navigation/nav_actions.dart';
import '../../../../core/navigation/routes.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/theme_colors.dart';
import '../../../../l10n/l10n.dart';
import '../../../../shared/utils/date_format.dart';
import '../../../../shared/widgets/section_label.dart';
import '../../../../shared/widgets/selectable_chip.dart';
import '../../../bible/domain/models/bible_books.dart';
import '../../domain/plan_schedule.dart';
import '../../domain/plan_state.dart';
import '../plan_text.dart';
import '../providers/reading_plan_providers.dart';

/// Start a ready-made plan, or choose the books and days of your own. Shows
/// every day before anything is saved.
class StartPlanScreen extends ConsumerStatefulWidget {
  final String? templateKey;
  const StartPlanScreen({super.key, this.templateKey});

  @override
  ConsumerState<StartPlanScreen> createState() => _StartPlanScreenState();
}

class _StartPlanScreenState extends ConsumerState<StartPlanScreen> {
  late final _template = PlanTemplate.values
      .where((p) => p.key == widget.templateKey)
      .firstOrNull;
  late final _ready = _template?.build();

  final _name = TextEditingController();
  final _days = TextEditingController(text: '30');
  final _books = <int>{};
  late int _start = ref.read(todayProvider);
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _days.dispose();
    super.dispose();
  }

  List<int> get _chosen => _books.toList()..sort();

  int get _chapters => _books.fold(
      0, (n, id) => n + BibleBooks.books[id - 1].chapterCount);

  PlanSchedule? get _schedule {
    if (_template != null) return _ready;
    final days = int.tryParse(_days.text) ?? 0;
    return _books.isEmpty || days < 1 ? null : PlanSchedule.split(_chosen, days);
  }

  /// What a plan of your own is called if you do not name it.
  String get _suggestedName {
    final names = [for (final id in _chosen) BibleBooks.books[id - 1].name];
    return names.length <= 3
        ? names.join(', ')
        : l10n(context).planBooksAndMore(names.first, names.length - 1);
  }

  Future<void> _pickStart() async {
    final today = dateFromKey(ref.read(todayProvider));
    final picked = await showDatePicker(
      context: context,
      initialDate: dateFromKey(_start),
      firstDate: DateTime(today.year - 1, today.month, today.day),
      lastDate: DateTime(today.year + 2, today.month, today.day),
    );
    if (picked != null && mounted) setState(() => _start = dateKey(picked));
  }

  Future<void> _save(PlanSchedule schedule) async {
    final t = l10n(context);
    final router = GoRouter.of(context);
    final stillHere = whileHere(context);
    final typed = _name.text.trim();
    final title = _template != null
        ? planTemplateTitle(t, _template)
        : typed.isEmpty
            ? _suggestedName
            : typed;
    setState(() => _saving = true);
    await tryPlanChange(context, () async {
      final id = await ref.read(readingPlanRepositoryProvider).start(
            title: title,
            schedule: schedule,
            startDay: _start,
            templateKey: _template?.key,
          );
      // Not if they went back meanwhile: it would replace that screen.
      if (stillHere()) {
        router.pushReplacement(Routes.readingPlanFor(id));
      }
    });
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = l10n(context);
    final schedule = _schedule;
    return Scaffold(
      backgroundColor: context.pageGround,
      appBar: AppBar(
        title: Text(_template == null
            ? t.planMakeYourOwn
            : planTemplateTitle(t, _template)),
        backgroundColor: context.pageGround,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: FilledButton(
          onPressed:
              schedule == null || _saving ? null : () => _save(schedule),
          child: Text(t.planStart),
        ),
      ),
      body: CustomScrollView(slivers: [
        SliverList.list(children: [
          if (_template == null) ..._ownPlan(t),
          ListTile(
            leading: const Icon(Icons.event_outlined),
            title: Text(t.planStartDate),
            subtitle: Text(formatMediumDate(dateFromKey(_start))),
            trailing: const Icon(Icons.chevron_right),
            onTap: _pickStart,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: SectionLabel(schedule != null
                ? t.planDays(schedule.length)
                : _books.isEmpty
                    ? t.planChooseBooks
                    : t.planEnterDays),
          ),
        ]),
        if (schedule != null)
          SliverList.builder(
            itemCount: schedule.length,
            itemBuilder: (_, i) => ListTile(
              dense: true,
              title: Text(describeReadings(schedule.days[i])),
              subtitle: Text('${t.planDay(i + 1)} · ${formatShortDate(
                dateFromKey(_start).add(Duration(days: i)),
              )}'),
            ),
          ),
      ]),
    );
  }

  List<Widget> _ownPlan(AppLocalizations t) => [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: TextField(
            controller: _name,
            maxLength: 60,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: t.name,
              hintText: _books.isEmpty ? null : _suggestedName,
              counterText: '',
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: TextField(
            controller: _days,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(4),
            ],
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: t.planNumberOfDays,
              helperText: _books.isEmpty ? null : t.planMostDays(_chapters),
            ),
          ),
        ),
        for (final testament in Testament.values)
          _testament(t, testament),
      ];

  Widget _testament(AppLocalizations t, Testament testament) {
    final ids = [
      for (final (i, b) in BibleBooks.books.indexed)
        if (b.testament == testament) i + 1,
    ];
    final all = ids.every(_books.contains);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
                testament == Testament.old ? t.oldTestament : t.newTestament),
            value: all
                ? true
                : ids.any(_books.contains)
                    ? null
                    : false,
            tristate: true,
            onChanged: (_) => setState(
                () => all ? _books.removeAll(ids) : _books.addAll(ids)),
          ),
          Wrap(
            spacing: AppTheme.spacing8,
            runSpacing: AppTheme.spacing8,
            children: [
              for (final id in ids)
                SelectableChip(
                  label: BibleBooks.books[id - 1].name,
                  isSelected: _books.contains(id),
                  onTap: () => setState(() =>
                      _books.contains(id) ? _books.remove(id) : _books.add(id)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
