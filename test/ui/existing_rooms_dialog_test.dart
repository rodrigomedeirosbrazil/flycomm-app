import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flycomm/room/models.dart';
import 'package:flycomm/ui/existing_rooms_dialog.dart';

Room _room(int id, String? name, List<String> who) => Room(
  id: id,
  name: name,
  frequencyHz: 148180000,
  inviteCode: 'FLY-TEST',
  createdBy: 1,
  members: [
    for (final (i, n) in who.indexed)
      Member(id: i + 1, displayName: n, role: 'member'),
  ],
);

void main() {
  late Future<ExistingRoomsChoice?> result;

  Future<void> open(WidgetTester tester, List<Room> rooms) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () {
              result = showExistingRoomsDialog(
                context,
                frequencyHz: 148180000,
                rooms: rooms,
              );
            },
            child: const Text('abrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
  }

  testWidgets('diz que já tem gente na frequência e mostra quem', (
    tester,
  ) async {
    await open(tester, [
      _room(5, 'Equipe Rocket', ['Parangolé']),
    ]);

    expect(find.text('Já tem sala na 148.180'), findsOneWidget);
    expect(find.text('Equipe Rocket'), findsOneWidget);
    expect(find.text('Parangolé'), findsOneWidget);
  });

  testWidgets('tocar na sala escolhe entrar nela', (tester) async {
    final rocket = _room(5, 'Equipe Rocket', ['Parangolé']);
    await open(tester, [
      rocket,
      _room(7, null, ['Ana']),
    ]);

    await tester.tap(find.text('Equipe Rocket'));
    await tester.pumpAndSettle();

    final choice = await result;
    expect(choice, isA<EnterRoom>());
    expect((choice! as EnterRoom).room.id, 5);
  });

  testWidgets('"Criar outra" escolhe criar mesmo assim', (tester) async {
    await open(tester, [
      _room(5, 'Equipe Rocket', ['Parangolé']),
    ]);

    await tester.tap(find.text('Criar outra'));
    await tester.pumpAndSettle();

    expect(await result, isA<CreateAnother>());
  });

  testWidgets('Cancelar não escolhe nada', (tester) async {
    await open(tester, [
      _room(5, 'Equipe Rocket', ['Parangolé']),
    ]);

    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();

    expect(await result, isNull);
  });

  test('membersSummary conta o resto depois de 3 nomes', () {
    expect(
      membersSummary(_room(1, null, ['Ana', 'Beto', 'Tiago', 'Rui', 'Eva'])),
      'Ana, Beto, Tiago e mais 2',
    );
    expect(membersSummary(_room(1, null, ['Ana', 'Beto'])), 'Ana, Beto');
  });
}
