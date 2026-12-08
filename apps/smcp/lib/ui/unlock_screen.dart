import 'package:material_ui/material_ui.dart';

import '../services.dart';
import 'pin_pad.dart';
import 'setup_screen.dart';
import 'theme.dart';

class UnlockScreen extends StatefulWidget {
  const UnlockScreen({super.key, required this.services, required this.onUnlocked});

  final Services services;
  final VoidCallback onUnlocked;

  @override
  State<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<UnlockScreen> {
  String? _error;
  bool _busy = false;

  Future<void> _submit(String pin) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final s = widget.services;
    final ok = await s.vault.unlock(pin, s.deviceSecret);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _busy = false;
        _error = 'Wrong PIN';
      });
      return;
    }
    try {
      final api = s.newApi();
      await api.login(s.vault.setting('mobile')!, s.vault.signLogin, s.deviceId);
      s.api = api;
    } catch (_) {}
    widget.onUnlocked();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                PinPad(
                  title: 'Enter PIN',
                  subtitle: 'Unlock SMCP',
                  error: _error,
                  onCompleted: _busy ? (_) {} : _submit,
                ),
                const SizedBox(height: 16),
                TextButton(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => SetupScreen(
                      services: widget.services,
                      forceRecover: true,
                      onDone: widget.onUnlocked,
                    ),
                  )),
                  child: Text('Forgot PIN? Restore with 9 words', style: TextStyles.tab),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
