import 'package:flutter/widgets.dart';

import '../../../../l10n/l10n.dart';
import '../../domain/models/bible_highlight_entity.dart';

/// What to call [color]: the user's name for it, a preset's name, or its hex.
String highlightColorLabel(BuildContext context, HighlightColor color) {
  final t = l10n(context);
  return color.label ??
      switch (color.name) {
        'yellow' => t.highlightYellow,
        'green' => t.highlightGreen,
        'blue' => t.highlightBlue,
        'pink' => t.highlightPink,
        'orange' => t.highlightOrange,
        'purple' => t.highlightPurple,
        _ => color.name,
      };
}
