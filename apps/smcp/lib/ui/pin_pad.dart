import 'package:material_ui/material_ui.dart';

import 'theme.dart';

class PinPad extends StatefulWidget {
  const PinPad({
    super.key,
    required this.title,
    required this.onCompleted,
    this.subtitle,
    this.error,
    this.length = 6,
  });

  final String title;
  final String? subtitle;
  final String? error;
  final int length;
  final void Function(String pin) onCompleted;

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  String _pin = '';

  @override
  void didUpdateWidget(PinPad old) {
    super.didUpdateWidget(old);
    if (widget.error != null && widget.error != old.error) _pin = '';
  }

  void _tap(String d) {
    if (_pin.length >= widget.length) return;
    setState(() => _pin += d);
    if (_pin.length == widget.length) {
      final pin = _pin;
      widget.onCompleted(pin);
    }
  }

  void _back() {
    if (_pin.isNotEmpty) setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(widget.title, style: TextStyles.display.copyWith(fontSize: 24)),
        const SizedBox(height: 6),
        Text(widget.error ?? widget.subtitle ?? '',
            textAlign: TextAlign.center,
            style: widget.error != null
                ? TextStyles.body.copyWith(color: Palette.black)
                : TextStyles.body),
        const SizedBox(height: 28),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(widget.length, (i) {
            final filled = i < _pin.length;
            return Container(
              width: 14,
              height: 14,
              margin: const EdgeInsets.symmetric(horizontal: 7),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: filled ? Palette.black : Colors.transparent,
                border: Border.all(color: filled ? Palette.black : Palette.ink40),
              ),
            );
          }),
        ),
        const SizedBox(height: 36),
        for (final row in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
          ['', '0', '<'],
        ])
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: row.map(_key).toList(),
          ),
      ],
    );
  }

  Widget _key(String d) {
    if (d.isEmpty) return const SizedBox(width: 76, height: 68);
    final isBack = d == '<';
    return InkResponse(
      onTap: isBack ? _back : () => _tap(d),
      radius: 38,
      highlightColor: Palette.ink5,
      splashColor: Palette.ink5,
      child: SizedBox(
        width: 76,
        height: 68,
        child: Center(
          child: isBack
              ? const Icon(Icons.backspace_outlined, size: 22, color: Palette.ink60)
              : Text(d, style: TextStyles.display.copyWith(fontSize: 28)),
        ),
      ),
    );
  }
}
