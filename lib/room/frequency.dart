/// Os 6 dígitos que o piloto digita são a frequência em kHz: `148180` é
/// 148,180 MHz. Ignora tudo que não é dígito, para valer `148.180` e
/// `148 180`. Devolve Hz, inteiro, ou `null` se não sobrarem exatamente 6.
int? frequencyHzFromDigits(String input) {
  final digits = input.replaceAll(RegExp(r'\D'), '');
  if (digits.length != 6) return null;

  return int.parse(digits) * 1000;
}

/// `148180000` vira `'148.180'` (MHz com três casas).
String formatFrequency(int hz) {
  final khz = hz ~/ 1000;
  final mhz = khz ~/ 1000;
  final fraction = (khz % 1000).toString().padLeft(3, '0');

  return '$mhz.$fraction';
}
