import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/theme_colors.dart';
import '../../../../l10n/l10n.dart';
import '../../../../shared/widgets/sheets/sheets.dart';
import '../../domain/models/bible_highlight_entity.dart';

/// Lets the user pick a colour to add to [existing]. Null if dismissed.
Future<HighlightColor?> showHighlightColorPicker(
  BuildContext context, {
  required List<HighlightColor> existing,
}) =>
    showSelahSheet<HighlightColor>(context,
        builder: (_) => _PickerSheet(existing: existing));

class _PickerSheet extends StatefulWidget {
  final List<HighlightColor> existing;
  const _PickerSheet({required this.existing});

  @override
  State<_PickerSheet> createState() => _PickerSheetState();
}

class _PickerSheetState extends State<_PickerSheet> {
  double _hue = 190;
  double _strength = 0.5;
  late Color _picked = _fromSliders();
  bool _hexValid = true;
  late final _hex = TextEditingController(text: _hexOf(_picked));
  final _name = TextEditingController();

  /// From a pale wash to a strong marker, in one control.
  static Color _swatch(double hue, double strength) =>
      HSLColor.fromAHSL(1, hue, 0.75, 0.92 - 0.37 * strength).toColor();

  Color _fromSliders() => _swatch(_hue, _strength);

  static String _hexOf(Color c) =>
      HighlightColor.custom(c).name.substring(1);

  @override
  void dispose() {
    _hex.dispose();
    _name.dispose();
    super.dispose();
  }

  void _onSlider(VoidCallback change) => setState(() {
        change();
        _picked = _fromSliders();
        _hexValid = true;
        _hex.text = _hexOf(_picked);
      });

  void _onHex(String text) => setState(() {
        final color = HighlightColor.parseHex(text);
        _hexValid = color != null;
        if (color == null) return;
        _picked = color;
        final hsl = HSLColor.fromColor(color);
        _hue = hsl.hue;
        _strength = ((0.92 - hsl.lightness) / 0.37).clamp(0.0, 1.0);
      });

  @override
  Widget build(BuildContext context) {
    final t = l10n(context);
    final color = HighlightColor.custom(_picked);
    final lightened =
        AppTheme.contrastRatio(AppTheme.onHighlight, _picked) <
            HighlightColor.minContrast;
    // By look, not by name: a preset's hex typed in is still that preset.
    final duplicate = widget.existing.any((c) =>
        c.backgroundColor.toARGB32() == color.backgroundColor.toARGB32());
    final note = duplicate
        ? t.highlightColorInList
        : lightened
            ? t.highlightLightened
            : null;

    return SelahSheet(
      title: t.addHighlightColor,
      icon: Icons.palette_outlined,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            key: const Key('highlight-preview'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: color.backgroundColor,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              t.highlightSampleVerse,
              style: const TextStyle(
                  fontSize: 17, height: 1.5, color: AppTheme.onHighlight),
            ),
          ),
          // Always takes its line, so the sliders do not jump under a finger.
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(note ?? ' ',
                style: AppTheme.caption.copyWith(color: context.mutedText)),
          ),
          _GradientSlider(
            label: t.highlightHue,
            value: _hue / 360,
            colors: [
              for (var h = 0; h <= 360; h += 30) _swatch(h % 360, _strength),
            ],
            onChanged: (v) => _onSlider(() => _hue = v * 360),
          ),
          _GradientSlider(
            label: t.highlightStrength,
            value: _strength,
            colors: [_swatch(_hue, 0), _swatch(_hue, 1)],
            onChanged: (v) => _onSlider(() => _strength = v),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('highlight-hex'),
            controller: _hex,
            onChanged: _onHex,
            autocorrect: false,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp('[#0-9a-fA-F]')),
              LengthLimitingTextInputFormatter(7),
            ],
            decoration: selahFieldDecoration(
              context,
              hint: t.highlightHex,
              accent: AppTheme.brandBlue,
              errorText: _hexValid ? null : t.highlightHexInvalid,
            ).copyWith(labelText: t.highlightHex),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('highlight-name'),
            controller: _name,
            maxLength: 30,
            textCapitalization: TextCapitalization.sentences,
            decoration: selahFieldDecoration(
              context,
              hint: t.highlightColorName,
              accent: AppTheme.brandBlue,
            ),
          ),
        ],
      ),
      primaryLabel: t.add,
      onPrimary: duplicate || !_hexValid
          ? null
          : () => Navigator.of(context)
              .pop(color.withLabel(_name.text.trim())),
    );
  }
}

class _GradientSlider extends StatelessWidget {
  final String label;
  final double value;
  final List<Color> colors;
  final ValueChanged<double> onChanged;

  const _GradientSlider({
    required this.label,
    required this.value,
    required this.colors,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 72,
          child: Text(label,
              style: AppTheme.caption.copyWith(color: context.mutedText)),
        ),
        Expanded(
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                height: 14,
                margin: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: colors),
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: context.hairline),
                ),
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: Colors.transparent,
                  inactiveTrackColor: Colors.transparent,
                  thumbColor: Theme.of(context).colorScheme.primary,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                // Merged, or the name and the slider are read as two things.
                child: MergeSemantics(
                  child: Semantics(
                    label: label,
                    child: Slider(value: value, onChanged: onChanged),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
