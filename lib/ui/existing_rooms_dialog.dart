import 'package:flutter/material.dart';

import '../room/frequency.dart';
import '../room/models.dart';

/// O que o piloto escolheu ao criar sala numa frequência que já tem sala.
sealed class ExistingRoomsChoice {
  const ExistingRoomsChoice();
}

/// Entrar numa das salas que já estão na frequência.
final class EnterRoom extends ExistingRoomsChoice {
  const EnterRoom(this.room);

  final Room room;
}

/// Criar outra sala na mesma frequência, sabendo que já existe uma.
final class CreateAnother extends ExistingRoomsChoice {
  const CreateAnother();
}

/// "Ana, Beto, Tiago e mais 3": até 3 nomes e o resto contado (D6).
String membersSummary(Room room) {
  final names = room.members.map((m) => m.displayName).toList();
  final shown = names.take(3).join(', ');
  final more = names.length - 3;
  return more > 0 ? '$shown e mais $more' : shown;
}

/// Mostrado pelo + quando a frequência digitada já tem sala.
///
/// Sem ele, dois pilotos que criam "a mesma" sala cada um no seu aparelho ficam
/// em duas salas com o mesmo nome e a mesma frequência, cada um falando sozinho,
/// e nada na tela mostra isso. Criar outra continua possível (D2 da spec da
/// sala pela frequência), mas como escolha, não como acidente. Devolve `null`
/// quando o piloto cancela.
Future<ExistingRoomsChoice?> showExistingRoomsDialog(
  BuildContext context, {
  required int frequencyHz,
  required List<Room> rooms,
}) => showDialog<ExistingRoomsChoice>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text('Já tem sala na ${formatFrequency(frequencyHz)}'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final room in rooms)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(room.title),
              subtitle: Text(membersSummary(room)),
              trailing: const Icon(Icons.login),
              onTap: () => Navigator.pop(context, EnterRoom(room)),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, const CreateAnother()),
        child: const Text('Criar outra'),
      ),
    ],
  ),
);
