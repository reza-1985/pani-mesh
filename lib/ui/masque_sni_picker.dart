import 'package:flutter/material.dart';

import '../models/settings.dart';
import '../state/app_state.dart';
import 'prefs.dart';

const _customSniKey = '__custom__';

/// Displays the MASQUE SNI picker dialog ("Auto", all numbered presets, or
/// "Custom…") and writes the chosen value to `masque.sni`.
Future<void> showMasqueSniPicker(BuildContext context, AppState state) async {
  final value = state.readString('masque.sni');
  final isAuto = MasqueSettings.isAuto(value);
  final presets = MasqueSettings.sniPresets;
  final selected = await showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('MASQUE SNI'),
      children: [
        RadioGroup<String>(
          groupValue: isAuto || presets.contains(value) ? value : null,
          onChanged: (v) => Navigator.of(context).pop(v),
          child: Column(
            children: [
              RadioListTile<String>(
                value: MasqueSettings.sniAuto,
                title: const Text('Auto'),
                subtitle: Text('Try all ${presets.length} SNIs automatically'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              ),
              for (var i = 0; i < presets.length; i++)
                RadioListTile<String>(
                  value: presets[i],
                  title: Text('${i + 1}. ${presets[i]}'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                ),
              ListTile(
                title: const Text('Custom…'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                onTap: () => Navigator.of(context).pop(_customSniKey),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  if (selected == null || selected == value) return;
  if (selected == _customSniKey) {
    if (!context.mounted) return;
    final custom = await showTextInputDialog(
      context,
      title: 'SNI',
      initial: isAuto || presets.contains(value) ? '' : value,
      hint: MasqueSettings.defaultSni,
      validator: validateHost,
    );
    if (custom != null) state.write('masque.sni', custom);
    return;
  }
  state.write('masque.sni', selected);
}
