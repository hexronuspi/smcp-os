import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../services.dart';
import 'fields.dart';
import 'pin_pad.dart';
import 'theme.dart';

enum _Step { choose, form, pin, words }

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key, required this.services, required this.onDone, this.forceRecover = false});

  final Services services;
  final VoidCallback onDone;
  final bool forceRecover;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  late _Step _step = widget.forceRecover ? _Step.form : _Step.choose;
  late bool _recover = widget.forceRecover;

  final _url = TextEditingController();
  final _key = TextEditingController();
  final _mobile = TextEditingController();
  final _name = TextEditingController();
  final _invite = TextEditingController();
  final _wordsIn = TextEditingController();

  int _pinStage = 0;
  String? _firstPin;
  String? _pinError;
  String? _error;
  bool _busy = false;
  List<String> _words = [];

  @override
  void dispose() {
    for (final c in [_url, _key, _mobile, _name, _invite, _wordsIn]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _formValid =>
      _url.text.trim().isNotEmpty && _key.text.trim().isNotEmpty && _mobile.text.trim().isNotEmpty;

  void _toPin() {
    if (!_formValid) {
      setState(() => _error = 'Enter server URL, access key and mobile number');
      return;
    }
    if (_recover) {
      final input = _wordsIn.text.trim().toLowerCase().split(RegExp(r'\s+'));
      if (!widget.services.mnemonic.isValid(input)) {
        setState(() => _error = 'Those 9 words are not valid');
        return;
      }
      _words = input;
    }
    setState(() {
      _error = null;
      _pinStage = 0;
      _firstPin = null;
      _step = _Step.pin;
    });
  }

  void _onPin(String pin) {
    if (_pinStage == 0) {
      setState(() {
        _firstPin = pin;
        _pinStage = 1;
        _pinError = null;
      });
    } else if (pin != _firstPin) {
      setState(() {
        _pinStage = 0;
        _firstPin = null;
        _pinError = 'PINs did not match';
      });
    } else {
      _recover ? _doRecover(pin) : _doCreate(pin);
    }
  }

  Future<void> _doCreate(String pin) async {
    setState(() => _busy = true);
    try {
      final s = widget.services;
      final identity = s.crypto.generateIdentity();
      final res = await s.vault.create(
        pin: pin,
        deviceSecret: s.deviceSecret,
        identity: identity,
        settings: {'server_url': _url.text.trim(), 'api_key': _key.text.trim(), 'mobile': _mobile.text.trim()},
      );
      final api = s.newApi();
      final userId = await api.signup(
        phone: _mobile.text.trim(),
        inviteCode: _invite.text.trim(),
        displayName: _name.text.trim(),
        identityPub: identity.box.publicKey,
        signingPub: identity.sign.publicKey,
        recoveryBlob: res.recoveryBlob,
        deviceId: s.deviceId,
      );
      await api.login(_mobile.text.trim(), s.vault.signLogin, s.deviceId);
      await s.vault.saveSettings({'user_id': userId});
      s.api = api;
      setState(() {
        _busy = false;
        _words = res.words;
        _step = _Step.words;
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _pinStage = 0;
        _firstPin = null;
        _error = _msg(e);
        _step = _Step.form;
      });
    }
  }

  Future<void> _doRecover(String pin) async {
    setState(() => _busy = true);
    try {
      final s = widget.services;
      final api = ApiClient(baseUrl: _url.text.trim(), apiKey: _key.text.trim());
      final blob = await api.fetchRecovery(_mobile.text.trim());
      final ok = await s.vault.recover(
        words: _words,
        deviceSecret: s.deviceSecret,
        newPin: pin,
        recoveryBlob: blob,
      );
      if (!ok) {
        setState(() {
          _busy = false;
          _pinStage = 0;
          _firstPin = null;
          _error = 'Recovery failed';
          _step = _Step.form;
        });
        return;
      }
      await s.vault.saveSettings(
          {'server_url': _url.text.trim(), 'api_key': _key.text.trim(), 'mobile': _mobile.text.trim()});
      await api.login(_mobile.text.trim(), s.vault.signLogin, s.deviceId);
      await s.vault.saveSettings({'user_id': api.userId!});
      s.api = api;
      widget.onDone();
    } catch (e) {
      setState(() {
        _busy = false;
        _pinStage = 0;
        _firstPin = null;
        _error = _msg(e);
        _step = _Step.form;
      });
    }
  }

  String _msg(Object e) => e is ApiException ? e.message : 'Something went wrong';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: switch (_step) {
                _Step.choose => _choose(),
                _Step.form => _form(),
                _Step.pin => _pin(),
                _Step.words => _wordsView(),
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _choose() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('SMCP', style: TextStyles.display),
          const SizedBox(height: 4),
          Text('Private, encrypted, for your family.', style: TextStyles.body),
          const SizedBox(height: 28),
          BlackButton(label: 'Create account', onTap: () => setState(() {
                _recover = false;
                _step = _Step.form;
              })),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => setState(() {
              _recover = true;
              _step = _Step.form;
            }),
            child: Text('Restore with 9 words', style: TextStyles.tabActive),
          ),
        ],
      );

  Widget _form() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_recover ? 'Restore account' : 'Create account', style: TextStyles.display.copyWith(fontSize: 26)),
          const SizedBox(height: 16),
          Field(controller: _url, label: 'Server URL'),
          Field(controller: _key, label: 'Access key'),
          Field(controller: _mobile, label: 'Mobile number', keyboardType: TextInputType.phone),
          if (!_recover) ...[
            Field(controller: _name, label: 'Display name'),
            Field(controller: _invite, label: 'Invite code'),
          ],
          if (_recover)
            Field(controller: _wordsIn, label: 'Your 9 recovery words'),
          if (_error != null) ...[
            const SizedBox(height: 4),
            Text(_error!, style: TextStyles.body.copyWith(color: Palette.black)),
          ],
          const SizedBox(height: 12),
          BlackButton(
            label: _recover ? 'Continue' : 'Continue',
            busy: _busy,
            onTap: _toPin,
          ),
        ],
      );

  Widget _pin() => PinPad(
        key: ValueKey('pin-$_pinStage'),
        title: _pinStage == 0 ? 'Create PIN' : 'Confirm PIN',
        subtitle: 'Typed only here, never sent anywhere',
        error: _pinError,
        onCompleted: _busy ? (_) {} : _onPin,
      );

  Widget _wordsView() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Your 9 recovery words', style: TextStyles.display.copyWith(fontSize: 24)),
          const SizedBox(height: 6),
          Text('Write these down and keep them safe. They are the only way back in if you forget your PIN.',
              style: TextStyles.body),
          const SizedBox(height: 20),
          GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: 2.6,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            children: [
              for (var i = 0; i < _words.length; i++)
                Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: Palette.line),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  alignment: Alignment.center,
                  child: Text('${i + 1}. ${_words[i]}', style: TextStyles.tabActive),
                ),
            ],
          ),
          const SizedBox(height: 24),
          BlackButton(label: 'I have saved them', onTap: widget.onDone),
        ],
      );
}
