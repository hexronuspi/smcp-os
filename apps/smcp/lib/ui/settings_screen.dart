import 'package:material_ui/material_ui.dart';

import '../services.dart';
import 'theme.dart';

class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key, required this.services});

  final Services services;

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

const _oem = {
  'autostart': ('Autostart', 'Turn ON so the phone restarts SMCP after a reboot or kill.'),
  'battery': ('Battery saver', 'Choose "No restrictions".'),
  'background': ('Other permissions', 'Allow "Start in background" and "Display pop-up windows while running in background".'),
  'recents': ('Lock in recents', 'Open recent apps, long-press or swipe down on SMCP and tap the lock. Also turn off "Clean up memory after locking" in Security.'),
};

class _SettingsTabState extends State<SettingsTab> {
  bool _on = false;
  bool _busy = false;
  List<String> _steps = const [];

  @override
  void initState() {
    super.initState();
    widget.services.backgroundEnabled().then((v) => mounted ? setState(() => _on = v) : null);
    widget.services.oemSteps().then((v) => mounted ? setState(() => _steps = v) : null);
  }

  Future<void> _toggle(bool v) async {
    setState(() => _busy = true);
    try {
      v ? await widget.services.enableBackground() : await widget.services.disableBackground();
      _on = v;
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not change setting')));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final phone = widget.services.vault.setting('mobile') ?? '';
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('ACCOUNT', style: TextStyles.section),
        const SizedBox(height: 6),
        Text(phone, style: TextStyles.headline),
        const SizedBox(height: 24),
        Text('SAFETY COLLECTION', style: TextStyles.section),
        const SizedBox(height: 6),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          activeThumbColor: Palette.black,
          value: _on,
          onChanged: _busy ? null : _toggle,
          title: Text('Background collection', style: TextStyles.headline),
          subtitle: Text(
            _on
                ? 'Running. A persistent notification is shown. Keeps collecting even when locked or after reboot until you turn it off.'
                : 'Off. Turn on to collect location, battery, signal and motion for the admin. Shows a persistent notification while active.',
            style: TextStyles.body,
          ),
        ),
        if (_steps.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text('XIAOMI PHONE SETUP', style: TextStyles.section),
          const SizedBox(height: 6),
          Text('Xiaomi stops background apps unless all of these are set.', style: TextStyles.meta),
          for (final k in _steps)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_oem[k]!.$1, style: TextStyles.headline),
              subtitle: Text(_oem[k]!.$2, style: TextStyles.body),
              trailing: k == 'recents' ? null : const Icon(Icons.open_in_new, color: Palette.ink30),
              onTap: k == 'recents' ? null : () => widget.services.openOemStep(k),
            ),
        ],
      ],
    );
  }
}
