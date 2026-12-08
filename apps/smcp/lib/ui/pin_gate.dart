import 'package:material_ui/material_ui.dart';

import '../services.dart';
import 'pin_pad.dart';

Future<bool> requirePin(BuildContext context, Services services, {String subtitle = 'Confirm your PIN'}) async =>
    await Navigator.of(context).push<bool>(MaterialPageRoute(
        fullscreenDialog: true, builder: (_) => _PinGate(services: services, subtitle: subtitle))) ??
    false;

class _PinGate extends StatefulWidget {
  const _PinGate({required this.services, required this.subtitle});
  final Services services;
  final String subtitle;

  @override
  State<_PinGate> createState() => _PinGateState();
}

class _PinGateState extends State<_PinGate> {
  String? _error;
  bool _busy = false;

  Future<void> _submit(String pin) async {
    setState(() => _busy = true);
    final ok = await widget.services.vault.unlock(pin, widget.services.deviceSecret);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _error = 'Wrong PIN';
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              child: PinPad(
                  title: 'Enter PIN',
                  subtitle: widget.subtitle,
                  error: _error,
                  onCompleted: _busy ? (_) {} : _submit),
            ),
          ),
        ),
      );
}
