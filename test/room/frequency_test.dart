import 'package:flutter_test/flutter_test.dart';
import 'package:flycomm/room/frequency.dart';

void main() {
  test('6 dígitos viram Hz, com ou sem separador', () {
    expect(frequencyHzFromDigits('148180'), 148180000);
    expect(frequencyHzFromDigits('148.180'), 148180000);
    expect(frequencyHzFromDigits(' 148 180 '), 148180000);
  });

  test('quantidade de dígitos diferente de 6 não é frequência', () {
    expect(frequencyHzFromDigits('14818'), isNull);
    expect(frequencyHzFromDigits('1481800'), isNull);
    expect(frequencyHzFromDigits(''), isNull);
  });

  test('formata em MHz com três casas', () {
    expect(formatFrequency(145550000), '145.550');
    expect(formatFrequency(148180000), '148.180');
  });
}
