import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flycomm/ui/frequency_field.dart';

void main() {
  String? completed;

  Future<void> pump(WidgetTester tester) async {
    completed = null;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: FrequencyField(onCompleted: (v) => completed = v),
      ),
    ));
  }

  testWidgets('digitar 148180 dispara onCompleted com os 6 dígitos',
      (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), '148180');
    expect(completed, '148180');
  });

  testWidgets('colar 148.180 vira 148180', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), '148.180');
    expect(completed, '148180');
  });

  testWidgets('menos de 6 dígitos não dispara', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), '14818');
    expect(completed, isNull);
  });

  testWidgets('mostra cada dígito na sua caixa', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), '148');
    await tester.pump();
    expect(find.text('1'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    expect(find.text('8'), findsOneWidget);
  });

  testWidgets('só abre o teclado numérico', (tester) async {
    await pump(tester);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.keyboardType, TextInputType.number);
  });
}
