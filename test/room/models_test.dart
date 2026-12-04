import 'package:flutter_test/flutter_test.dart';
import 'package:flycomm/room/models.dart';

Map<String, dynamic> _json({String? name, int? frequencyHz}) => {
      'id': 1,
      'name': name,
      'frequency_hz': frequencyHz,
      'invite_code': 'FLY-TEST',
      'created_by': 1,
      'members': <dynamic>[],
    };

void main() {
  test('sala sem nome é intitulada pela frequência', () {
    final room = Room.fromJson(_json(frequencyHz: 148180000));

    expect(room.name, isNull);
    expect(room.title, '148.180');
  });

  test('o nome vence a frequência no título', () {
    final room = Room.fromJson(_json(name: 'Voo', frequencyHz: 148180000));

    expect(room.title, 'Voo');
  });

  test('sala antiga sem nome e sem frequência', () {
    expect(Room.fromJson(_json()).title, 'Sala sem nome');
  });

  test('copyWith clearName tira o nome', () {
    final room = Room.fromJson(_json(name: 'Voo', frequencyHz: 148180000));

    expect(room.copyWith(clearName: true).name, isNull);
    expect(room.copyWith().name, 'Voo');
  });
}
