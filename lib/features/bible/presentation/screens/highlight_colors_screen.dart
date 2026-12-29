import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/theme_colors.dart';
import '../../../../l10n/l10n.dart';
import '../../../../shared/widgets/sheets/sheets.dart';
import '../../data/highlight_palette_repository.dart';
import '../../domain/models/bible_highlight_entity.dart';
import '../providers/bible_chapter_providers.dart';
import '../widgets/highlight_color_label.dart';
import '../widgets/highlight_color_picker_sheet.dart';

/// Settings → Highlight colors: which colours the reader offers, in what order.
class HighlightColorsScreen extends ConsumerStatefulWidget {
  const HighlightColorsScreen({super.key});

  @override
  ConsumerState<HighlightColorsScreen> createState() =>
      _HighlightColorsScreenState();
}

class _HighlightColorsScreenState extends ConsumerState<HighlightColorsScreen> {
  /// The list as just edited, shown until the database reports the same one.
  /// Without it a dragged row would jump back for a moment.
  List<HighlightColor>? _edited;

  Future<void> _save(List<HighlightColor> colors) async {
    setState(() => _edited = colors);
    try {
      await ref.read(highlightPaletteRepositoryProvider).save(colors);
    } catch (_) {
      if (!mounted) return;
      setState(() => _edited = null);
      _say(l10n(context).couldNotSaveHighlightColors);
    }
  }

  void _say(String message) => ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating));

  Future<void> _add(List<HighlightColor> colors) async {
    final added = await showHighlightColorPicker(context, existing: colors);
    if (added != null && mounted) await _save([...colors, added]);
  }

  Future<void> _rename(List<HighlightColor> colors, int index) async {
    final t = l10n(context);
    final name = await showInputSheet(
      context,
      title: t.renameHighlightColor,
      confirmLabel: t.rename,
      initialValue: highlightColorLabel(context, colors[index]),
      maxLength: 30,
    );
    if (name == null || !mounted) return;
    await _save([...colors]..[index] = colors[index].withLabel(name));
  }

  Future<void> _restore() async {
    final t = l10n(context);
    final confirmed = await showConfirmSheet(
      context,
      title: t.restoreDefaultColors,
      message: t.restoreDefaultColorsMessage,
      confirmLabel: t.reset,
      icon: Icons.restart_alt,
    );
    if (confirmed && mounted) await _save(HighlightColor.presets);
  }

  @override
  Widget build(BuildContext context) {
    final t = l10n(context);
    ref.listen(highlightPaletteProvider, (_, next) {
      final stored = next.valueOrNull;
      if (_edited != null &&
          stored != null &&
          encodeHighlightPalette(stored) == encodeHighlightPalette(_edited!)) {
        setState(() => _edited = null);
      }
    });
    final colors = _edited ?? ref.watch(highlightPaletteProvider).valueOrNull;

    return Scaffold(
      backgroundColor: context.pageGround,
      appBar: AppBar(
        title: Text(t.highlightColors),
        backgroundColor: context.pageGround,
        elevation: 0,
        scrolledUnderElevation: 0,
        actions: [
          IconButton(
            tooltip: t.restoreDefaultColors,
            icon: const Icon(Icons.restart_alt),
            onPressed: colors == null ? null : _restore,
          ),
        ],
      ),
      body: colors == null
          ? const Center(child: CircularProgressIndicator())
          : ReorderableListView.builder(
              padding: const EdgeInsets.all(AppTheme.spacing16),
              buildDefaultDragHandles: false,
              header: Padding(
                padding: const EdgeInsets.only(bottom: AppTheme.spacing16),
                child: Text(t.highlightColorsIntro,
                    style:
                        AppTheme.caption.copyWith(color: context.mutedText)),
              ),
              footer: Padding(
                padding: const EdgeInsets.only(top: AppTheme.spacing8),
                child: TextButton.icon(
                  onPressed: () => _add(colors),
                  icon: const Icon(Icons.add),
                  label: Text(t.addHighlightColor),
                ),
              ),
              itemCount: colors.length,
              onReorderItem: (from, to) {
                final next = [...colors];
                next.insert(to, next.removeAt(from));
                _save(next);
              },
              itemBuilder: (context, i) => _row(context, colors, i),
            ),
    );
  }

  Widget _row(BuildContext context, List<HighlightColor> colors, int i) {
    final t = l10n(context);
    final color = colors[i];
    return Material(
      key: ValueKey(color.name),
      color: Colors.transparent,
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: color.backgroundColor,
            shape: BoxShape.circle,
            border: Border.all(color: context.hairline),
          ),
          child: const ExcludeSemantics(
            child: Text('Aa', style: TextStyle(color: AppTheme.onHighlight)),
          ),
        ),
        title: Text(highlightColorLabel(context, color)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PopupMenuButton<VoidCallback>(
              tooltip: t.moreOptions,
              onSelected: (action) => action(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: () => _rename(colors, i),
                  child: Text(t.rename),
                ),
                PopupMenuItem(
                  value: () => colors.length == 1
                      ? _say(t.highlightKeepOne)
                      : _save([...colors]..removeAt(i)),
                  child: Text(t.remove),
                ),
              ],
            ),
            ReorderableDragStartListener(
              index: i,
              child: const SizedBox(
                width: 44,
                height: 44,
                child: Icon(Icons.drag_handle),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
