import 'package:flutter/material.dart';

import 'scope.dart';

Future<void> showCompanionSettings(BuildContext context) async {
  final s = AppScope.read(context);
  final key = TextEditingController(text: s.apiKey);
  var hidden = true;
  var mode = s.themeMode;
  var autoSend = s.queue.autoSend;
  var autoServe = s.autoServe;
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        scrollable: true,
        title: const Text('Companion settings'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionTitle('SteamGridDB'),
              TextField(
                controller: key,
                obscureText: hidden,
                decoration: InputDecoration(
                  labelText: 'Your API key',
                  border: const OutlineInputBorder(),
                  helperText: 'steamgriddb.com → Preferences → API. Kept on this computer only.',
                  suffixIcon: IconButton(
                    icon: Icon(hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                    onPressed: () => setState(() => hidden = !hidden),
                  ),
                ),
              ),
              const SectionTitle('Look'),
              SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(value: ThemeMode.system, label: Text('As the system'), icon: Icon(Icons.brightness_auto)),
                  ButtonSegment(value: ThemeMode.light, label: Text('Light'), icon: Icon(Icons.light_mode)),
                  ButtonSegment(value: ThemeMode.dark, label: Text('Dark'), icon: Icon(Icons.dark_mode)),
                ],
                selected: {mode},
                onSelectionChanged: (v) => setState(() => mode = v.first),
              ),
              const SectionTitle('Transfers'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Send to the card at once'),
                subtitle: const Text('Off: what is made waits on the Transfers page until you send it.'),
                value: autoSend,
                onChanged: (v) => setState(() => autoSend = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Auto serve on start'),
                value: autoServe,
                onChanged: (v) => setState(() => autoServe = v),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              await s.setApiKey(key.text);
              await s.setThemeMode(mode);
              s.queue.autoSend = autoSend;
              await s.prefs.set('autoSend', autoSend);
              await s.prefs.set('autoServe', autoServe);
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}
