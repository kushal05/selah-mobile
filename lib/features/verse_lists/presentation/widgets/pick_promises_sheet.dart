import 'package:flutter/material.dart';

import '../../../../core/sync/models/promise_model.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../l10n/l10n.dart';
import '../../../../shared/widgets/sheets/sheets.dart';

/// Lets the user tick any of [promises]. Null if dismissed.
Future<List<PromiseModel>?> pickPromises(
        BuildContext context, List<PromiseModel> promises) =>
    showSelahSheet<List<PromiseModel>>(context,
        builder: (_) => _PickPromises(promises: promises));

class _PickPromises extends StatefulWidget {
  final List<PromiseModel> promises;
  const _PickPromises({required this.promises});

  @override
  State<_PickPromises> createState() => _PickPromisesState();
}

class _PickPromisesState extends State<_PickPromises> {
  final _chosen = <String>{};

  @override
  Widget build(BuildContext context) {
    final t = l10n(context);
    return SelahSheet(
      title: t.addFromPromises,
      icon: Icons.bookmark_outline,
      expandBody: true,
      body: ListView.builder(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        itemCount: widget.promises.length,
        itemBuilder: (_, i) {
          final p = widget.promises[i];
          return CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            activeColor: AppTheme.brandBlue,
            title: Text(p.reference),
            subtitle:
                Text(p.content, maxLines: 2, overflow: TextOverflow.ellipsis),
            value: _chosen.contains(p.id),
            onChanged: (on) => setState(
                () => on! ? _chosen.add(p.id) : _chosen.remove(p.id)),
          );
        },
      ),
      primaryLabel: t.addSelectedCount(_chosen.length),
      onPrimary: _chosen.isEmpty
          ? null
          : () => Navigator.of(context).pop([
                for (final p in widget.promises)
                  if (_chosen.contains(p.id)) p,
              ]),
    );
  }
}
