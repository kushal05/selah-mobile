import 'package:equatable/equatable.dart';
import 'package:flutter/material.dart';

import '../../../../core/sync/models/sync_entity.dart';
import '../../../../core/theme/app_theme.dart';

/// A highlight colour: one of six presets, or one the user picked.
///
/// Stored by [name]: a preset's own name, or `#RRGGBB`. Two colours are equal
/// when their names are; [label] is only what the user calls it.
///
/// Highlighted text is always [AppTheme.onHighlight], so a picked colour is
/// lightened until that text reads on it. That happens here, in the only way to
/// make one, so an unreadable highlight cannot exist.
@immutable
class HighlightColor {
  final String name;
  final Color backgroundColor;

  /// Darker partner, for glyphs and outlines
  final Color foregroundColor;

  /// The user's own name for it, if they gave one
  final String? label;

  const HighlightColor._(this.name, this.backgroundColor, this.foregroundColor,
      [this.label]);

  static const yellow =
      HighlightColor._('yellow', Color(0xFFFFF9C4), Color(0xFFF9A825));
  static const green =
      HighlightColor._('green', Color(0xFFC8E6C9), Color(0xFF2E7D32));
  static const blue =
      HighlightColor._('blue', Color(0xFFBBDEFB), Color(0xFF1565C0));
  static const pink =
      HighlightColor._('pink', Color(0xFFF8BBD0), Color(0xFFC2185B));
  static const orange =
      HighlightColor._('orange', Color(0xFFFFE0B2), Color(0xFFEF6C00));
  static const purple =
      HighlightColor._('purple', Color(0xFFE1BEE7), Color(0xFF7B1FA2));

  /// What the reader offers until the user edits the list.
  static const presets = [yellow, green, blue, pink, orange, purple];

  /// WCAG's minimum for body text.
  static const minContrast = 4.5;

  /// The user's colour, lightened (keeping its hue) if text would not read.
  factory HighlightColor.custom(Color picked) {
    var hsl = HSLColor.fromColor(picked.withValues(alpha: 1));
    var color = _rounded(hsl.toColor());
    while (AppTheme.contrastRatio(AppTheme.onHighlight, color) < minContrast) {
      hsl = hsl.withLightness((hsl.lightness + 0.01).clamp(0.0, 1.0));
      color = _rounded(hsl.toColor());
    }
    final hex = (color.toARGB32() & 0xFFFFFF)
        .toRadixString(16)
        .padLeft(6, '0')
        .toUpperCase();
    return HighlightColor._(
      '#$hex',
      color,
      hsl.withLightness(hsl.lightness * 0.45).toColor(),
    );
  }

  /// The channels as they will be stored, so what is measured is what is shown.
  static Color _rounded(Color c) => Color(c.toARGB32());

  /// The colour stored as [name], or null if it is not one.
  static HighlightColor? tryParse(String name) {
    for (final preset in presets) {
      if (preset.name == name) return preset;
    }
    final rgb = parseHex(name);
    return rgb == null ? null : HighlightColor.custom(rgb);
  }

  /// Reads `RRGGBB`, with or without a leading `#`.
  static Color? parseHex(String text) {
    final match = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(text.trim());
    return match == null
        ? null
        : Color(0xFF000000 | int.parse(match[1]!, radix: 16));
  }

  /// A name from a newer build is shown as yellow but keeps its name, so
  /// saving the highlight here does not turn it yellow everywhere.
  static HighlightColor fromName(String name) =>
      tryParse(name) ??
      HighlightColor._(name, yellow.backgroundColor, yellow.foregroundColor);

  HighlightColor withLabel(String? label) => HighlightColor._(
      name, backgroundColor, foregroundColor, label == '' ? null : label);

  @override
  bool operator ==(Object other) =>
      other is HighlightColor && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => 'HighlightColor($name)';
}

/// Domain entity representing a Bible verse highlight.
///
/// Implements [SyncEntity] so highlights are written to the oplog and
/// synced across the user's devices. Flutter-only entity type for now
/// (pending Worker support — same pattern as feedbackThread).
@immutable
class BibleHighlightEntity extends Equatable implements SyncEntity {
  @override
  final String id;
  final String userId;
  final int bookId;
  final int chapter;
  final int verseStart;
  final int verseEnd;
  final HighlightColor color;
  final String note;
  @override
  final int version;
  final int createdAt;
  @override
  final int updatedAt;

  /// Set only on the copy a DELETE operation is built from, so its payload
  /// says `deleted: 1` and another device removes the row instead of
  /// treating the operation as an update.
  final bool deleted;

  const BibleHighlightEntity({
    required this.id,
    this.userId = '',
    required this.bookId,
    required this.chapter,
    required this.verseStart,
    required this.verseEnd,
    required this.color,
    this.note = '',
    this.version = 1,
    required this.createdAt,
    required this.updatedAt,
    this.deleted = false,
  });

  // ── SyncEntity ────────────────────────────────────────────────────────────

  @override
  bool get isDeleted => deleted;

  @override
  int? get trashedAt => null;

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'userId': userId,
        'bookId': bookId,
        'chapter': chapter,
        'verseStart': verseStart,
        'verseEnd': verseEnd,
        'color': color.name,
        'note': note,
        'version': version,
        'deleted': deleted ? 1 : 0,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
      };

  /// Whether this highlight covers a single verse.
  bool get isSingleVerse => verseStart == verseEnd;

  /// Whether a given verse number falls within this highlight's range.
  bool coversVerse(int verse) => verse >= verseStart && verse <= verseEnd;

  /// Whether this highlight has a user note.
  bool get hasNote => note.isNotEmpty;

  BibleHighlightEntity copyWith({
    String? id,
    String? userId,
    int? bookId,
    int? chapter,
    int? verseStart,
    int? verseEnd,
    HighlightColor? color,
    String? note,
    int? version,
    int? createdAt,
    int? updatedAt,
    bool? deleted,
  }) {
    return BibleHighlightEntity(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      bookId: bookId ?? this.bookId,
      chapter: chapter ?? this.chapter,
      verseStart: verseStart ?? this.verseStart,
      verseEnd: verseEnd ?? this.verseEnd,
      color: color ?? this.color,
      note: note ?? this.note,
      version: version ?? this.version,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      deleted: deleted ?? this.deleted,
    );
  }

  /// Returns a new entity with bumped version and current updatedAt.
  BibleHighlightEntity copyWithUpdate({
    HighlightColor? color,
    String? note,
    int? verseStart,
    int? verseEnd,
  }) {
    return copyWith(
      color: color,
      note: note,
      verseStart: verseStart,
      verseEnd: verseEnd,
      version: version + 1,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }

  @override
  List<Object?> get props =>
      [id, userId, bookId, chapter, verseStart, verseEnd, color, note, version, deleted];
}
