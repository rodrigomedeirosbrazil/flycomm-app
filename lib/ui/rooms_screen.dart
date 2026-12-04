import 'package:flutter/material.dart';

import '../room/api_client.dart';
import '../room/frequency.dart';
import '../room/models.dart';
import 'app_scope.dart';
import 'existing_rooms_dialog.dart';
import 'frequency_field.dart';
import 'room_screen.dart';
import 'settings_screen.dart';
import 'update_banner.dart';

class RoomsScreen extends StatefulWidget {
  const RoomsScreen({super.key});

  @override
  State<RoomsScreen> createState() => _RoomsScreenState();
}

class _RoomsScreenState extends State<RoomsScreen> {
  late Future<List<Room>> _rooms;
  bool _joining = false;

  @override
  void initState() {
    super.initState();
    // Uma vez por abertura, depois que a lista aparece. Em `initState` e não em
    // `didChangeDependencies`, que roda a cada `_reload`.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      AppScope.of(context).updates?.checkOnStart();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rooms = AppScope.of(context).rooms.mine();
  }

  void _reload() => setState(() {
        _rooms = AppScope.of(context).rooms.mine();
      });

  /// Abre a sala e **recarrega a lista ao voltar**.
  ///
  /// Renomear a sala acontece lá dentro, e esta lista é
  /// um `Future` resolvido uma vez: sem recarregar, ela segue mostrando o nome
  /// velho até o app reiniciar. O `room.updated` chega para quem está dentro
  /// da sala; esta tela não está.
  Future<void> _openRoom(Room room) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => RoomScreen(room: room)),
    );
    if (mounted) _reload();
  }

  String _message(Object error) =>
      error is ApiException ? error.message : '$error';

  void _snack(String text) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(text)));

  /// Entra na frequência: o sexto dígito dispara a busca, sem botão.
  Future<void> _joinFrequency() async {
    final digits = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Entrar na frequência'),
        content: FrequencyField(
          onCompleted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    );

    final hz = digits == null ? null : frequencyHzFromDigits(digits);
    if (hz == null || !mounted) return;

    final scope = AppScope.of(context);
    setState(() => _joining = true);

    List<Room> found;
    try {
      found = await scope.rooms.searchByFrequency(hz);
    } catch (error) {
      if (!mounted) return;
      setState(() => _joining = false);
      _snack('Não deu para buscar: ${_message(error)}');
      return;
    }
    if (!mounted) return;
    setState(() => _joining = false);

    if (found.isEmpty) {
      await _createRoom(frequencyHz: hz, asked: true);
      return;
    }

    final Room? chosen;
    if (found.length == 1) {
      final room = found.single;
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Entrar em ${room.title}?'),
          content: Text(membersSummary(room)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Entrar'),
            ),
          ],
        ),
      );
      chosen = yes == true ? room : null;
    } else {
      chosen = await showDialog<Room>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text('Salas na ${formatFrequency(hz)}'),
          children: [
            for (final room in found)
              ListTile(
                title: Text(room.title),
                subtitle: Text(membersSummary(room)),
                onTap: () => Navigator.pop(context, room),
              ),
          ],
        ),
      );
    }

    if (chosen == null || !mounted) return;

    await _enter(chosen);
  }

  /// Entra pelo id e abre a sala. Idempotente para quem já é membro (D4).
  Future<void> _enter(Room chosen) async {
    final scope = AppScope.of(context);
    setState(() => _joining = true);
    try {
      final room = await scope.rooms.joinRoom(chosen.id);
      if (!mounted) return;
      setState(() => _joining = false);
      _reload();
      await _openRoom(room);
    } catch (error) {
      if (!mounted) return;
      setState(() => _joining = false);
      _snack('Não deu para entrar: ${_message(error)}');
    }
  }

  /// Cria e **abre** a sala criada. Vindo da busca vazia, a frequência já está
  /// escolhida ("Ninguém na 148.180. Criar sala?") e só o nome falta; vindo do
  /// +, o piloto digita a frequência aqui, e o campo não envia sozinho.
  ///
  /// Vindo do +, a frequência ainda não foi buscada, e é aqui que se busca:
  /// se já tem sala nela, o piloto escolhe entre entrar e criar outra. Sem
  /// isso, dois aparelhos que "criam a mesma sala" ficam em duas salas iguais
  /// na lista, cada um falando sozinho.
  Future<void> _createRoom({int? frequencyHz, bool asked = false}) async {
    final scope = AppScope.of(context);
    final name = TextEditingController();
    var digits = '';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: Text(asked
              ? 'Ninguém na ${formatFrequency(frequencyHz!)}. Criar sala?'
              : 'Nova sala'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!asked)
                  FrequencyField(
                    onCompleted: (value) => setDialog(() => digits = value),
                    onChanged: (value) => setDialog(() => digits = value),
                  ),
                TextField(
                  controller: name,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Nome da sala (opcional)',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: asked || frequencyHzFromDigits(digits) != null
                  ? () => Navigator.pop(context, true)
                  : null,
              child: const Text('Criar'),
            ),
          ],
        ),
      ),
    );

    final chosen = name.text.trim();
    name.dispose();

    final hz = frequencyHz ?? frequencyHzFromDigits(digits);
    if (confirmed != true || hz == null || !mounted) return;

    if (!asked) {
      final List<Room> found;
      try {
        found = await scope.rooms.searchByFrequency(hz);
      } catch (error) {
        if (!mounted) return;
        _snack('Não deu para buscar: ${_message(error)}');
        return;
      }
      if (!mounted) return;

      if (found.isNotEmpty) {
        final choice = await showExistingRoomsDialog(
          context,
          frequencyHz: hz,
          rooms: found,
        );
        if (!mounted) return;

        switch (choice) {
          case null:
            return;
          case EnterRoom(:final room):
            await _enter(room);
            return;
          case CreateAnother():
            break;
        }
      }
    }

    try {
      final room = await scope.rooms
          .create(name: chosen.isEmpty ? null : chosen, frequencyHz: hz);
      if (!mounted) return;
      _reload();
      await _openRoom(room);
    } catch (error) {
      if (!mounted) return;
      _snack('Não deu para criar: ${_message(error)}');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Minhas salas'),
          actions: [
            IconButton(
              onPressed: () => _createRoom(),
              icon: const Icon(Icons.add),
              tooltip: 'Nova sala',
            ),
            IconButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
              ),
              icon: const Icon(Icons.settings_outlined),
              tooltip: 'Configuração',
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _joining ? null : _joinFrequency,
          icon: _joining
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.settings_input_antenna),
          label: const Text('Entrar na frequência'),
        ),
        body: Column(
          children: [
            if (AppScope.of(context).updates case final updates?)
              UpdateBanner(controller: updates),
            Expanded(child: _list()),
          ],
        ),
      );

  Widget _list() => FutureBuilder<List<Room>>(
          future: _rooms,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              // A tela de arranque falha pelo mesmo motivo e tem botão; esta
              // não tinha, e o piloto ficava sem saída a não ser matar o app.
              return _Refreshable(
                onRefresh: _reload,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('Não deu para buscar suas salas.\n\n${snapshot.error}',
                        textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _reload,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Tentar de novo'),
                    ),
                  ],
                ),
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }

            final rooms = snapshot.data!;
            if (rooms.isEmpty) {
              // Envolvido no refresh de propósito: alguém pode te adicionar a
              // uma sala enquanto você olha para esta frase.
              return _Refreshable(
                onRefresh: _reload,
                child: const Text(
                  'Nenhuma sala ainda.\nCrie uma no + ou entre pela frequência.',
                  textAlign: TextAlign.center,
                ),
              );
            }

            return RefreshIndicator(
              onRefresh: () async => _reload(),
              child: ListView.separated(
                itemCount: rooms.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final room = rooms[index];
                  return ListTile(
                    title: Text(room.title),
                    subtitle: Text('${room.members.length} piloto(s)'),
                    trailing: room.frequencyHz == null
                        ? null
                        : Text(formatFrequency(room.frequencyHz!)),
                    onTap: () => _openRoom(room),
                  );
                },
              ),
            );
          },
        );
}

/// Conteúdo centralizado que ainda assim aceita puxar para atualizar.
///
/// Um `Center` não rola, e `RefreshIndicator` só dispara sobre um scrollable
/// que aceita overscroll — daí o `AlwaysScrollableScrollPhysics` e a altura
/// forçada pelo `ConstrainedBox`.
class _Refreshable extends StatelessWidget {
  const _Refreshable({required this.onRefresh, required this.child});

  final VoidCallback onRefresh;
  final Widget child;

  @override
  Widget build(BuildContext context) => RefreshIndicator(
        onRefresh: () async => onRefresh(),
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      );
}
