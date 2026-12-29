import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notify/core/theme/app_theme.dart';
import 'package:notify/features/bible/data/highlight_palette_repository.dart';
import 'package:notify/features/bible/domain/models/bible_highlight_entity.dart';

void main() {
  double contrast(HighlightColor c) =>
      AppTheme.contrastRatio(AppTheme.onHighlight, c.backgroundColor);

  test('text reads on any colour that can be picked', () {
    for (var r = 0; r < 256; r += 15) {
      for (var g = 0; g < 256; g += 15) {
        for (var b = 0; b < 256; b += 15) {
          final c = HighlightColor.custom(Color.fromARGB(255, r, g, b));
          expect(contrast(c), greaterThanOrEqualTo(4.5), reason: '$r,$g,$b');
        }
      }
    }
    for (final c in HighlightColor.presets) {
      expect(contrast(c), greaterThanOrEqualTo(4.5));
    }
  });

  test('a readable colour is kept exactly; a dark one keeps its hue', () {
    expect(HighlightColor.custom(const Color(0xFF7FB3D5)).name, '#7FB3D5');
    const navy = Color(0xFF102060);
    final light = HighlightColor.custom(navy);
    expect(light.name, isNot('#102060'));
    expect(HSLColor.fromColor(light.backgroundColor).hue,
        closeTo(HSLColor.fromColor(navy).hue, 3));
  });

  test('a colour survives being stored', () {
    for (final c in [
      ...HighlightColor.presets,
      HighlightColor.custom(const Color(0xFF000000)),
      HighlightColor.custom(const Color(0xFF7FB3D5)),
    ]) {
      final back = HighlightColor.fromName(c.name);
      expect(back, c);
      expect(back.backgroundColor, c.backgroundColor);
    }
    final unknown = HighlightColor.fromName('mauve-from-the-future');
    expect(unknown.backgroundColor, HighlightColor.yellow.backgroundColor);
    expect(unknown.name, 'mauve-from-the-future',
        reason: 'saving it here must not turn it yellow on newer phones');
  });

  test('a palette keeps order and names, and skips what it cannot read', () {
    final colors = [
      HighlightColor.pink.withLabel('Promises'),
      HighlightColor.custom(const Color(0xFF7FB3D5)),
      HighlightColor.yellow,
    ];
    final back = decodeHighlightPalette(encodeHighlightPalette(colors));
    expect(back, colors);
    expect(back.map((c) => c.label), ['Promises', null, null]);

    expect(decodeHighlightPalette('[{"c":"nope"},{"c":"blue"},{"c":"blue"},7]'),
        [HighlightColor.blue]);
    for (final bad in ['', '{}', '[]', '[{"c":"nope"}]']) {
      expect(decodeHighlightPalette(bad), HighlightColor.presets, reason: bad);
    }
  });

  test('the palette id is the one the server accepts', () {
    // The same pair is asserted by TestHighlightPaletteIDMatchesTheApp.
    expect(highlightPaletteId('11111111-1111-4111-8111-111111111111'),
        '8cb8cad0-8e7c-592b-9133-fe5cbaced169');
  });

  test('a colour read back is the same colour, however often', () {
    for (var rgb = 0; rgb < 0x1000000; rgb += 257) {
      final stored = HighlightColor.custom(Color(0xFF000000 | rgb));
      expect(HighlightColor.tryParse(stored.name), stored);
    }
  });
}
