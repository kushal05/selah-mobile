import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/theme_colors.dart';
import '../../../../l10n/l10n.dart';
import '../../../../shared/widgets/sheets/sheets.dart';
import '../../domain/verse_widget_style.dart';
import '../providers/verse_list_providers.dart';

/// Settings → Lock screen verses → Widget appearance. Changes save as they are
/// made; the widget follows a moment later.
class VerseWidgetAppearanceScreen extends ConsumerStatefulWidget {
  const VerseWidgetAppearanceScreen({super.key});

  @override
  ConsumerState<VerseWidgetAppearanceScreen> createState() =>
      _VerseWidgetAppearanceScreenState();
}

class _VerseWidgetAppearanceScreenState
    extends ConsumerState<VerseWidgetAppearanceScreen> {
  /// Where the slider is while it is held; saved when let go.
  int? _dragging;

  static String _font(AppLocalizations t, WidgetFont f) => switch (f) {
        WidgetFont.standard => t.widgetFontStandard,
        WidgetFont.serif => t.readerTypefaceSerif,
        WidgetFont.condensed => t.widgetFontCondensed,
        WidgetFont.typewriter => t.widgetFontTypewriter,
        WidgetFont.casual => t.widgetFontCasual,
        WidgetFont.handwriting => t.widgetFontHandwriting,
        // Names, the same in every language.
        WidgetFont.lora => 'Lora',
        WidgetFont.garamond => 'EB Garamond',
        WidgetFont.baskerville => 'Libre Baskerville',
        WidgetFont.playfair => 'Playfair Display',
        WidgetFont.cinzel => 'Cinzel',
        WidgetFont.nunito => 'Nunito',
        WidgetFont.poppins => 'Poppins',
        WidgetFont.caveat => 'Caveat',
        WidgetFont.greatVibes => 'Great Vibes',
      };

  static String _size(AppLocalizations t, WidgetTextSize s) => switch (s) {
        WidgetTextSize.auto => t.widgetSizeAuto,
        WidgetTextSize.small => t.widgetSizeSmall,
        WidgetTextSize.medium => t.widgetSizeMedium,
        WidgetTextSize.large => t.widgetSizeLarge,
        WidgetTextSize.extraLarge => t.widgetSizeExtraLarge,
      };

  /// Changes the look as saved, not as last drawn: two quick changes would
  /// otherwise leave only the second.
  void _save(VerseWidgetStyle Function(VerseWidgetStyle now) change) => ref
      .read(lockScreenVersesProvider.notifier)
      .update(style: change(ref.read(lockScreenVersesProvider).style));

  @override
  Widget build(BuildContext context) {
    final t = l10n(context);
    final settings = ref.watch(lockScreenVersesProvider);
    final style = settings.style.copyWith(transparency: _dragging);
    final list = lockScreenList(
        ref.watch(verseListsProvider).valueOrNull ?? const [], settings);
    final verse = list == null
        ? null
        : ref.watch(verseListItemsProvider(list.id)).valueOrNull?.firstOrNull;

    Widget choice<T extends Object>(IconData icon, String title, T value,
            List<T> values, String Function(T) label,
            VerseWidgetStyle Function(VerseWidgetStyle now, T) change,
            {String? hint}) =>
        ListTile(
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(label(value)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            final chosen = await showListSheet<T>(context,
                title: title,
                subtitle: hint,
                selected: value,
                items: [
                  for (final v in values)
                    SheetListItem(
                        value: v,
                        label: label(v),
                        fontFamily: v is WidgetFont ? v.family : null),
                ]);
            if (chosen != null && mounted) _save((now) => change(now, chosen));
          },
        );

    return Scaffold(
      backgroundColor: context.pageGround,
      appBar: AppBar(
        title: Text(t.widgetAppearance),
        backgroundColor: context.pageGround,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      body: Column(
        children: [
          // Stays put, so that every setting is changed in sight of it.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: VerseWidgetPreview(
              style: style,
              text: verse?.content ?? t.widgetSampleVerse,
              reference: verse == null
                  ? t.widgetSampleReference
                  : verse.translation.isEmpty
                      ? verse.reference
                      : '${verse.reference} (${verse.translation})',
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: AppTheme.spacing24),
              children: [
                ListTile(
                  leading: const Icon(Icons.opacity),
                  title: Text(t.widgetTransparency),
                  trailing: Text('${style.transparency}%'),
                  subtitle: Slider(
                    value: style.transparency.toDouble(),
                    max: 100,
                    divisions: 20,
                    label: '${style.transparency}%',
                    semanticFormatterCallback: (v) => '${v.round()}%',
                    onChanged: (v) => setState(() => _dragging = v.round()),
                    onChangeEnd: (v) {
                      _save((now) => now.copyWith(transparency: v.round()));
                      setState(() => _dragging = null);
                    },
                  ),
                ),
                choice(
                    Icons.contrast,
                    t.widgetColors,
                    style.colors,
                    WidgetColors.values,
                    (v) => switch (v) {
                          WidgetColors.auto => t.widgetColorsAuto,
                          WidgetColors.light => t.widgetColorsLight,
                          WidgetColors.dark => t.widgetColorsDark,
                        },
                    (now, v) => now.copyWith(colors: v),
                    hint: t.widgetColorsHint),
                choice(
                    Icons.format_size,
                    t.widgetVerseSize,
                    style.verseSize,
                    WidgetTextSize.values,
                    (v) => _size(t, v),
                    (now, v) => now.copyWith(verseSize: v),
                    hint: t.widgetSizeHint),
                choice(
                    Icons.font_download_outlined,
                    t.widgetVerseFont,
                    style.verseFont,
                    WidgetFont.values,
                    (v) => _font(t, v),
                    (now, v) => now.copyWith(verseFont: v)),
                choice(
                    Icons.text_fields,
                    t.widgetReferenceSize,
                    style.referenceSize,
                    WidgetTextSize.values.skip(1).toList(),
                    (v) => _size(t, v),
                    (now, v) => now.copyWith(referenceSize: v)),
                choice(
                    Icons.font_download_outlined,
                    t.widgetReferenceFont,
                    style.referenceFont,
                    WidgetFont.values,
                    (v) => _font(t, v),
                    (now, v) => now.copyWith(referenceFont: v)),
                SwitchListTile(
                  secondary: const Icon(Icons.format_align_center),
                  title: Text(t.widgetCentered),
                  value: style.centered,
                  onChanged: (v) => _save((now) => now.copyWith(centered: v)),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.swap_horiz),
                  title: Text(t.widgetButtons),
                  value: style.buttons,
                  onChanged: (v) => _save((now) => now.copyWith(buttons: v)),
                ),
                if (settings.style != const VerseWidgetStyle())
                  ListTile(
                    leading: const Icon(Icons.restart_alt),
                    title: Text(t.widgetResetAppearance),
                    onTap: () => _save((_) => const VerseWidgetStyle()),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The widget as Android will draw it, on a stand-in for the wallpaper. The
/// colours and sizes are those of `LockVerses.kt` and its layout.
class VerseWidgetPreview extends StatelessWidget {
  final VerseWidgetStyle style;
  final String text;
  final String reference;

  const VerseWidgetPreview({
    super.key,
    required this.style,
    required this.text,
    required this.reference,
  });

  static const _light = (
    surface: Color(0xFFFFFFFF),
    text: Color(0xFF14121F),
    reference: Color(0xFF2D6CDF),
    button: Color(0xFF14121F),
  );
  static const _dark = (
    surface: Color(0xFF1B1A24),
    text: Color(0xFFFFFFFF),
    reference: Color(0xFF9DBDFF),
    button: Color(0xFFFFFFFF),
  );
  static const _autoLight = (
    surface: Color(0xFFFFFFFF),
    text: Color(0xFF14121F),
    reference: Color(0xFF2D6CDF),
    button: Color(0xFF6B6878),
  );
  static const _autoDark = (
    surface: Color(0xFF1B1A24),
    text: Color(0xFFF4F3F8),
    reference: Color(0xFF5B8DEF),
    button: Color(0xFFA8A5B8),
  );

  @override
  Widget build(BuildContext context) {
    final colors = switch (style.colors) {
      WidgetColors.light => _light,
      WidgetColors.dark => _dark,
      // The phone's theme, which the app's may differ from.
      WidgetColors.auto =>
        MediaQuery.platformBrightnessOf(context) == Brightness.dark
            ? _autoDark
            : _autoLight,
    };
    final align = style.centered ? TextAlign.center : TextAlign.start;
    TextStyle font(WidgetFont f, double size) => TextStyle(
        fontFamily: f.family.isEmpty ? 'sans-serif' : f.family,
        fontSize: size,
        letterSpacing: 0,
        height: 1.17);
    Widget button(IconData icon) => SizedBox(
        width: 44, height: 40, child: Icon(icon, color: colors.button));

    return ExcludeSemantics(
      child: Container(
        height: 190,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: AppTheme.borderRadius2XL,
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF7FA8C9), Color(0xFF8C7BB5), Color(0xFFD9A08B)],
          ),
        ),
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
          decoration: BoxDecoration(
            color: colors.surface
                .withValues(alpha: (100 - style.transparency) / 100),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: LayoutBuilder(builder: (context, box) {
                    final scaler = MediaQuery.textScalerOf(context);
                    TextPainter lay(double size) => TextPainter(
                          text: TextSpan(
                              text: text, style: font(style.verseFont, size)),
                          textScaler: scaler,
                          textDirection: Directionality.of(context),
                        )..layout(maxWidth: box.maxWidth);
                    var size = style.verseSize.verse.toDouble();
                    if (style.verseSize == WidgetTextSize.auto) {
                      size = 20;
                      while (size > 12 && lay(size).height > box.maxHeight) {
                        size--;
                      }
                    }
                    final line = lay(size).preferredLineHeight;
                    return Align(
                      alignment: Alignment.center,
                      child: SizedBox(
                        width: double.infinity,
                        child: Text(text,
                            textAlign: align,
                            maxLines: (box.maxHeight / line)
                                .floor()
                                .clamp(1, 100),
                            overflow: TextOverflow.ellipsis,
                            style: font(style.verseFont, size)
                                .copyWith(color: colors.text)),
                      ),
                    );
                  }),
                ),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: Row(
                  children: [
                    if (style.buttons && style.centered)
                      button(Icons.chevron_left),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(reference,
                            textAlign: align,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: font(style.referenceFont,
                                    style.referenceSize.reference.toDouble())
                                .copyWith(
                                    color: colors.reference,
                                    fontWeight: FontWeight.w700)),
                      ),
                    ),
                    if (style.buttons && !style.centered)
                      button(Icons.chevron_left),
                    if (style.buttons) button(Icons.chevron_right),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
