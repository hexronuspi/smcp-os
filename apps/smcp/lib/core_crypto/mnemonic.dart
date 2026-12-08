import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

class Mnemonic {
  final List<String> words;
  const Mnemonic._(this.words);

  static Future<Mnemonic> load() async {
    final txt = await rootBundle.loadString('assets/wordlist.txt');
    return Mnemonic._(
      txt.split('\n').map((w) => w.trim()).where((w) => w.isNotEmpty).toList(),
    );
  }

  List<String> generate(Uint8List random, [int count = 9]) => List.generate(
        count,
        (i) => words[((random[i * 2] << 8) | random[i * 2 + 1]) % words.length],
      );

  int get randomBytesNeeded => 9 * 2;

  bool isValid(List<String> input) =>
      input.length == 9 && input.every((w) => words.contains(w.trim().toLowerCase()));

  String normalize(List<String> input) =>
      input.map((w) => w.trim().toLowerCase()).join(' ');
}
