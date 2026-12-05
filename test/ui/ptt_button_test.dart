import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flycomm/ui/ptt_button.dart';

Future<void> _pump(
  WidgetTester tester, {
  required Future<void> Function() onPress,
  required Future<void> Function() onRelease,
}) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: PttButton(onPress: onPress, onRelease: onRelease),
    ),
  ),
);

void main() {
  // A vibração é um canal de plataforma, e sem resposta o `await` dela nunca
  // volta num teste: o aperto parava ali e o teste passava ou falhava pelo
  // motivo errado.
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });

  testWidgets('toque rápido abre e fecha o microfone', (tester) async {
    var presses = 0;
    var releases = 0;

    await _pump(
      tester,
      onPress: () async => presses++,
      onRelease: () async => releases++,
    );

    await tester.tap(find.byType(PttButton));
    await tester.pumpAndSettle();

    expect(presses, 1);
    expect(releases, 1, reason: 'o microfone ficou aberto sem ninguém soltar');
    expect(find.text('FALANDO'), findsNothing);
  });

  // O `pressPtt` toca o bipe até o fim antes de abrir a captura, perto de um
  // segundo. Uma soltura que chegue nesse meio-tempo e rode na hora para um
  // gravador que ainda não começou — e o começo que vem depois fica aberto
  // para sempre. É o defeito da gravação travada de 04/12.
  testWidgets('a soltura espera o aperto terminar', (tester) async {
    final events = <String>[];
    final pressing = Completer<void>();

    await _pump(
      tester,
      onPress: () async {
        events.add('press começou');
        await pressing.future;
        events.add('press terminou');
      },
      onRelease: () async => events.add('release'),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PttButton)),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.up();
    await tester.pump();

    expect(events, [
      'press começou',
    ], reason: 'a soltura não pode rodar antes de o aperto terminar');

    pressing.complete();
    await tester.pumpAndSettle();

    expect(events, ['press começou', 'press terminou', 'release']);
  });

  // O microfone não abriu: quem apertou já tocou o bipe de falha. Soltar
  // depois tocaria o de "acabou" por cima, e o piloto ouviria que gravou.
  testWidgets('aperto que falha não solta', (tester) async {
    var releases = 0;

    await _pump(
      tester,
      onPress: () async => throw StateError('sem microfone'),
      onRelease: () async => releases++,
    );

    await tester.tap(find.byType(PttButton));
    await tester.pumpAndSettle();
    tester.takeException();

    expect(releases, 0);
    expect(find.text('FALANDO'), findsNothing);
  });
}
