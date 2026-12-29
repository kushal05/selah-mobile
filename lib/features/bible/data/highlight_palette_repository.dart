import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../../../core/sync/models/oplog_entry.dart';
import '../../../core/sync/repositories/synced_row_repository.dart';
import '../domain/models/bible_highlight_entity.dart';

/// The id of [userId]'s palette row. Derived, so every device edits the same
/// row. The server derives it too and refuses any other: changing the namespace
/// orphans every saved palette (`highlightPaletteNamespace` in sync.go).
String highlightPaletteId(String userId) =>
    const Uuid().v5('5d0c1f0e-6f57-4c43-9a3b-7a0f3c1f8e21', userId);

String encodeHighlightPalette(List<HighlightColor> colors) => jsonEncode([
      for (final c in colors) {'c': c.name, if (c.label != null) 'n': c.label},
    ]);

/// Reads a stored palette, skipping entries this build cannot read. Falls back
/// to the presets rather than leave the reader with no colours.
List<HighlightColor> decodeHighlightPalette(String json) {
  final colors = <HighlightColor>{};
  try {
    for (final entry in jsonDecode(json) as List) {
      if (entry case {'c': final String name}) {
        final color = HighlightColor.tryParse(name);
        final label = entry['n'];
        if (color != null) {
          colors.add(color.withLabel(label is String ? label : null));
        }
      }
    }
  } catch (_) {
    // Not a list: the presets below.
  }
  return colors.isEmpty ? HighlightColor.presets : colors.toList();
}

/// The colours the reader offers. Synced as one row per user; until the user
/// changes the list there is no row and the presets apply.
class HighlightPaletteRepository extends SyncedRowRepository {
  HighlightPaletteRepository(super.db, super.deviceId, super.userId);

  Stream<List<HighlightColor>> watch() {
    final query = db.select(db.highlightPalettes)
      ..where((p) => p.id.equals(highlightPaletteId(userId)));
    return query.watchSingleOrNull().map((row) => row == null || row.deleted == 1
        ? HighlightColor.presets
        : decodeHighlightPalette(row.colors));
  }

  Future<void> save(List<HighlightColor> colors) {
    assert(colors.isNotEmpty, 'the reader needs a colour to offer');
    return put(OplogEntityType.highlightPalette, highlightPaletteId(userId),
        {'colors': encodeHighlightPalette(colors)});
  }
}
