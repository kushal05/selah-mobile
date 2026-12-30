import 'dart:convert';

/// Which colours the widget uses. Named for the ground; the text is the
/// opposite, which is what matters once the ground is see-through.
enum WidgetColors { auto, light, dark }

/// The first ones are on every Android phone, by the name it knows them by. The
/// capitalised ones come with the app, in assets/fonts under that name: the home
/// screen cannot load those, so `LockVerses.kt` draws the text as a picture.
/// [family] is stored; never change one.
enum WidgetFont {
  standard(''),
  serif('serif'),
  condensed('sans-serif-condensed'),
  typewriter('monospace'),
  casual('casual'),
  handwriting('cursive'),
  lora('Lora'),
  garamond('EBGaramond'),
  baskerville('LibreBaskerville'),
  playfair('PlayfairDisplay'),
  cinzel('Cinzel'),
  nunito('Nunito'),
  poppins('Poppins'),
  caveat('Caveat'),
  greatVibes('GreatVibes');

  const WidgetFont(this.family);
  final String family;
}

/// Text sizes, in sp. [auto] fits the verse to the widget; it is not offered
/// for the reference, which is one short line.
enum WidgetTextSize {
  auto(0, 13),
  small(14, 11),
  medium(18, 13),
  large(22, 16),
  extraLarge(28, 20);

  const WidgetTextSize(this.verse, this.reference);
  final int verse;
  final int reference;
}

/// How the Android verse widget looks. The defaults are its look before it
/// could be changed.
class VerseWidgetStyle {
  /// 0 is solid, 100 leaves only the text.
  final int transparency;
  final WidgetColors colors;
  final WidgetTextSize verseSize;
  final WidgetFont verseFont;
  final WidgetTextSize referenceSize;
  final WidgetFont referenceFont;
  final bool centered;
  final bool buttons;

  const VerseWidgetStyle({
    this.transparency = 0,
    this.colors = WidgetColors.auto,
    this.verseSize = WidgetTextSize.auto,
    this.verseFont = WidgetFont.standard,
    this.referenceSize = WidgetTextSize.medium,
    this.referenceFont = WidgetFont.standard,
    this.centered = false,
    this.buttons = true,
  });

  VerseWidgetStyle copyWith({
    int? transparency,
    WidgetColors? colors,
    WidgetTextSize? verseSize,
    WidgetFont? verseFont,
    WidgetTextSize? referenceSize,
    WidgetFont? referenceFont,
    bool? centered,
    bool? buttons,
  }) =>
      VerseWidgetStyle(
        transparency: transparency ?? this.transparency,
        colors: colors ?? this.colors,
        verseSize: verseSize ?? this.verseSize,
        verseFont: verseFont ?? this.verseFont,
        referenceSize: referenceSize ?? this.referenceSize,
        referenceFont: referenceFont ?? this.referenceFont,
        centered: centered ?? this.centered,
        buttons: buttons ?? this.buttons,
      );

  /// Read by `LockVerses.kt`, and by [decode].
  Map<String, Object> toJson() => {
        'transparency': transparency,
        'colors': colors.name,
        'verseSize': verseSize.verse,
        'verseFont': verseFont.family,
        'referenceSize': referenceSize.reference,
        'referenceFont': referenceFont.family,
        'centered': centered,
        'buttons': buttons,
      };

  String encode() => jsonEncode(toJson());

  /// Anything missing or not understood takes its default.
  static VerseWidgetStyle decode(String? stored) {
    const base = VerseWidgetStyle();
    final Map<String, dynamic> json;
    try {
      json = jsonDecode(stored ?? '{}') as Map<String, dynamic>;
    } catch (_) {
      return base;
    }
    T pick<T>(List<T> of, Object? Function(T) by, String key, T fallback) =>
        of.where((v) => by(v) == json[key]).firstOrNull ?? fallback;
    final transparency = json['transparency'];
    return VerseWidgetStyle(
      transparency: transparency is int ? transparency.clamp(0, 100) : 0,
      colors:
          pick(WidgetColors.values, (v) => v.name, 'colors', base.colors),
      verseSize: pick(
          WidgetTextSize.values, (v) => v.verse, 'verseSize', base.verseSize),
      verseFont: pick(
          WidgetFont.values, (v) => v.family, 'verseFont', base.verseFont),
      // Not auto: it shares a size with medium.
      referenceSize: pick(WidgetTextSize.values.skip(1).toList(),
          (v) => v.reference, 'referenceSize', base.referenceSize),
      referenceFont: pick(WidgetFont.values, (v) => v.family, 'referenceFont',
          base.referenceFont),
      centered: json['centered'] == true,
      buttons: json['buttons'] != false,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is VerseWidgetStyle && other.encode() == encode();

  @override
  int get hashCode => encode().hashCode;
}
