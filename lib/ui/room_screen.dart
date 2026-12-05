import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../audio/cues.dart';
import '../audio/flight_session.dart';
import '../audio/gesture_ptt.dart';
import '../audio/media_buttons.dart';
import '../audio/player.dart';
import '../audio/recorder.dart';
import '../history/database.dart';
import '../room/models.dart';
import '../room/reverb_client.dart';
import '../room/room_session.dart';
import '../env.dart';
import 'app_scope.dart';
import 'message_tile.dart';
import 'ptt_button.dart';
import 'roster_sheet.dart';

class RoomScreen extends StatefulWidget {
  const RoomScreen({super.key, required this.room});

  final Room room;

  @override
  State<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends State<RoomScreen> with WidgetsBindingObserver {
  RoomSession? _session;
  FlightSession? _flight;
  GesturePtt? _gesture;
  ToneCues? _cues;
  StreamSubscription<MediaCommand>? _commands;
  String? _error;
  bool _micGranted = false;
  bool _inFlight = false;
  bool _gestureOpen = false;
  String? _lastProblem;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_session == null) _open();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  /// A metade que importa do botão de ajustes.
  ///
  /// Sem isto, o piloto concede a permissão, volta, e encontra a mesma frase
  /// dizendo que ele só ouve. Ele não tem como saber que o texto é que está
  /// velho.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || _micGranted) return;

    Permission.microphone.status.then((status) {
      if (mounted && status.isGranted) setState(() => _micGranted = true);
    });
  }

  Future<void> _open() async {
    final scope = AppScope.of(context);

    _micGranted = await Permission.microphone.request().isGranted;

    // Preparado agora, e não no primeiro PTT: montar o tom custa dezenas de
    // milissegundos, e pagá-los no aperto atrasaria o aviso de "pode falar".
    final cues = ToneCues()..prepare();

    final session = RoomSession(
      room: widget.room,
      budgets: scope.budgets,
      clock: scope.clock,
      reverb: ReverbClient(
        api: scope.api,
        appKey: Env.wsKey,
        host: Env.wsHost,
        port: Env.wsPort,
        useTls: Env.wsUseTls,
      ),
      catchup: scope.catchup,
      messageApi: scope.messageApi,
      history: scope.history,
      audioStore: scope.audioStore,
      uploader: scope.uploader,
      recorder: PttRecorder(
        segmentMax: scope.budgets.segmentMax,
        bitRate: scope.budgets.audioBitRate,
        serverNow: scope.clock.now,
      ),
      player: SegmentPlayer(),
      cues: cues,
    );

    _cues = cues;

    // Banner e não SnackBar: a falha que mais importa acontece com a tela
    // apagada, e um aviso passageiro morre antes de alguém ver. Este fica até
    // ser dispensado.
    session.playbackProblems.listen((problem) {
      if (mounted) setState(() => _lastProblem = problem);
    });

    session.gaps.listen((windowStart) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Houve um trecho que não deu para recuperar.'),
      ));
    });

    session.roomChanges.listen((_) {
      if (mounted) setState(() {});
    });

    final flight = FlightSession(onInterrupted: session.stopPlayback);
    flight.changes.listen((value) {
      if (mounted) setState(() => _inFlight = value);
    });

    _listenToTheHeadset(scope, session);

    try {
      await session.open();
      if (!mounted) return;
      setState(() {
        _session = session;
        _flight = flight;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '$error');
    }
  }

  /// O gesto no fone aciona o **mesmo** PTT do botão da tela: segmentador,
  /// upload, histórico, tudo igual. Nada de caminho paralelo — um caminho
  /// paralelo provaria que o gesto chega, e não que a mensagem sai.
  void _listenToTheHeadset(AppScope scope, RoomSession session) {
    final gesture = GesturePtt(
      start: session.pressPtt,
      stop: session.releasePtt,
      // Do servidor, não daqui. É o teto da fala aberta pelo gesto (§5.4 da
      // spec de 03/12), não o do segmento: a fala pelo fone dura até o segundo
      // toque, e o segmento só a corta em pedaços para subir.
      ceiling: scope.budgets.gestureTalkMax,
    );
    gesture.changes.listen((open) {
      if (mounted) setState(() => _gestureOpen = open);
    });

    // Banner, que fica até ser dispensado, e não SnackBar: quando isto falha a
    // tela costuma estar bloqueada, e um aviso que passa nunca chega a existir.
    gesture.problems.listen((error) {
      if (mounted) setState(() => _lastProblem = _explainPttFailure(error));
    });

    _commands = scope.mediaButtons.commands.listen((_) {
      // setState mesmo quando o gesto não vira gravação: o diagnóstico precisa
      // mostrar o comando que o antirrebote engoliu. É justamente ele que
      // distingue "o fone manda dois" de "eu toquei duas vezes".
      if (mounted) setState(() {});
      if (_micGranted) unawaited(gesture.handle());
    });

    _gesture = gesture;
  }

  /// Traduz a causa mais provável em vez de despejar a exceção.
  ///
  /// O iOS proíbe **iniciar** gravação com o app em segundo plano — não existe
  /// chave de Info.plist que libere, e o entitlement é restrito. É a regra que
  /// faz o gesto com a tela bloqueada funcionar no Android e não no iPhone. Ler
  /// `PlatformException(record, ...)` não ensinaria isso a ninguém.
  ///
  /// O estado do ciclo de vida é lido agora, não guardado: este ouvinte roda no
  /// instante da falha, com o app ainda onde estava.
  String _explainPttFailure(Object error) {
    final background =
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed;

    if (Platform.isIOS && background) {
      return 'O iPhone não deixa começar a gravar com o app em segundo plano, '
          'então o gesto não abriu o microfone — o bipe grave duplo foi isso. '
          'Com o app na frente funciona. No Android funciona até bloqueado.';
    }

    return 'Não deu para abrir o microfone: $error';
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _commands?.cancel();
    _gesture?.dispose();
    _cues?.dispose();
    _flight?.dispose();
    _session?.dispose();
    super.dispose();
  }

  /// Entrar em voo é explícito e feito com o app aberto (7.1 da spec): é o que
  /// mantém a escuta viva com a tela apagada, e o que diz ao piloto que o app
  /// assumiu o rádio.
  Future<void> _toggleFlight() async {
    final flight = _flight;
    if (flight == null) return;

    // Entrar em voo é a ação de que o piloto mais depende e a que ele menos
    // consegue conferir: ele liga, guarda o celular, e só descobre horas
    // depois. Falhar em silêncio aqui é o pior caso do app.
    //
    // O sentido é lido antes: depois da falha, `isInFlight` já não diz qual
    // das duas foi tentada, e "não deu para entrar" ao desligar manda o piloto
    // procurar o problema no lugar errado.
    final leaving = flight.isInFlight;
    try {
      if (leaving) {
        await flight.leave();
      } else {
        await flight.enter();
      }
    } catch (error) {
      if (!mounted) return;
      final action = leaving ? 'sair do voo' : 'entrar em voo';
      setState(() => _lastProblem = 'Não deu para $action: $error');
    }
  }

  Future<void> _renameRoom() async {
    final session = _session!;
    final scope = AppScope.of(context);
    final controller = TextEditingController(text: session.current.name ?? '');

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Renomear sala'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Nome'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );

    final name = controller.text.trim();
    controller.dispose();

    if (confirmed != true) return;

    // Sem setState: a mudança volta por room.updated e chega em todo mundo sem
    // recarregar. Campo vazio tira o nome, e a sala volta a aparecer pela
    // frequência.
    await scope.rooms.update(
      session.current.id,
      name: name.isEmpty ? null : name,
      clearName: name.isEmpty,
    );
  }

  /// A confirmação diz a verdade inteira, inclusive a parte tranquilizadora: o
  /// histórico é 100% local e permanente, e sair não o apaga. Uma confirmação
  /// que exagera o estrago treina o piloto a não ler as próximas.
  Future<void> _leaveRoom() async {
    final session = _session!;
    final scope = AppScope.of(context);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Sair de ${session.current.title}?'),
        content: const Text(
          'Você para de receber as falas desta sala. O histórico deste voo '
          'continua no aparelho. Para voltar, é só entrar na frequência '
          'de novo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sair'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    try {
      await scope.rooms.leave(session.current.id);
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() => _lastProblem = 'Não deu para sair: $error');
    }
  }

  /// Toca e, se não der, diz por quê. Silêncio sem explicação é
  /// indistinguível de app quebrado.
  Future<void> _play(RoomSession session, String messageId) async {
    final problem = await session.playFromHistory(messageId);

    if (problem == null || !mounted) return;

    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(problem)));
  }


  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.room.title)),
        body: Center(child: Text('Não deu para abrir a sala.\n\n$_error')),
      );
    }

    final session = _session;
    if (session == null) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.room.title)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final scope = AppScope.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(session.current.title),
        actions: [
          PopupMenuButton<String>(
            onSelected: (value) => switch (value) {
              'rename' => _renameRoom(),
              'leave' => _leaveRoom(),
              _ => null,
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'rename', child: Text('Renomear sala')),
              PopupMenuItem(value: 'leave', child: Text('Sair da sala')),
            ],
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(28),
          child: PresenceBar(session: session, me: scope.userId),
        ),
      ),
      body: Column(
        children: [
          if (_lastProblem != null)
            MaterialBanner(
              backgroundColor: Theme.of(context).colorScheme.errorContainer,
              content: Text(_lastProblem!),
              actions: [
                TextButton(
                  onPressed: () => setState(() => _lastProblem = null),
                  child: const Text('Entendi'),
                ),
              ],
            ),
          Expanded(
            child: StreamBuilder<List<LocalMessage>>(
              stream: session.messages,
              builder: (context, snapshot) {
                final rows = snapshot.data ?? const <LocalMessage>[];
                if (rows.isEmpty) {
                  return const Center(child: Text('Nada dito ainda.'));
                }
                // De trás para frente: o índice 0 — a fala mais nova — fica
                // embaixo, e a rolagem nasce colada nele. É o que dá o
                // autoscroll de graça, sem ScrollController e sem o salto que
                // um `jumpTo` no fim da lista produz. Quem rolou para cima
                // para reler algo fica onde estava, que é o certo.
                return StreamBuilder<String?>(
                  stream: session.nowPlaying,
                  initialData: session.nowPlayingId,
                  builder: (context, playing) => ListView.separated(
                    reverse: true,
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) => MessageTile(
                      message: rows[index],
                      isMine:
                          rows[index].direction == MessageDirection.outgoing ||
                              rows[index].authorId == scope.userId,
                      isPlaying: rows[index].id == playing.data,
                      onPlay: () => _play(session, rows[index].id),
                    ),
                  ),
                );
              },
            ),
          ),
          if (!_micGranted)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('Sem permissão de microfone: você só ouve.'),
                  ),
                  TextButton(
                    onPressed: openAppSettings,
                    child: const Text('Ajustes'),
                  ),
                ],
              ),
            ),
          if (_gestureOpen) const _GestureBar(),
          _FlightBar(
            inFlight: _inFlight,
            onToggle: _toggleFlight,
            gestureNeedsFlight: Platform.isIOS,
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: PttButton(
              enabled: _micGranted,
              onPress: session.pressPtt,
              onRelease: session.releasePtt,
            ),
          ),
        ],
      ),
    );
  }
}

/// O controle de entrar em voo.
///
/// Deliberadamente barulhento quando ligado: é o estado em que o app continua
/// ouvindo com a tela apagada, segura a tela acesa e consome bateria pelas duas
/// coisas, e o piloto precisa saber que está nele. Um interruptor discreto
/// seria pior, não melhor.
class _FlightBar extends StatelessWidget {
  const _FlightBar({
    required this.inFlight,
    required this.onToggle,
    required this.gestureNeedsFlight,
  });

  final bool inFlight;
  final Future<void> Function() onToggle;

  /// No iPhone o toque do fone só chega ao app que está tocando som, e fora de
  /// voo o flycomm fica calado — o toque vai para o último app de música, ou
  /// para lugar nenhum. Em voo o silêncio em laço do [FlightSession] faz o app
  /// contar como "tocando", e o gesto chega. Tocar silêncio também fora de voo
  /// foi descartado em 04/12: gasta bateria e corta a música dos outros apps
  /// assim que a sala abre. Fica o aviso.
  ///
  /// Só iOS porque foi lá que se mediu. O Android tem regra parecida (o botão
  /// vai para a última sessão de mídia que tocou), mas não foi testado.
  final bool gestureNeedsFlight;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Material(
      color: inFlight ? colors.tertiaryContainer : colors.surfaceContainerHighest,
      child: InkWell(
        onTap: onToggle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Icon(
                inFlight ? Icons.flight : Icons.flight_takeoff,
                color: inFlight ? colors.onTertiaryContainer : colors.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      inFlight ? 'EM VOO' : 'Entrar em voo',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: inFlight
                            ? colors.onTertiaryContainer
                            : colors.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      inFlight
                          ? 'A tela fica acesa, e você ouve mesmo se apagar'
                          : gestureNeedsFlight
                              ? 'Com a tela apagada, você para de receber. '
                                  'O gesto do fone só funciona em voo'
                              : 'Com a tela apagada, você para de receber',
                      style: TextStyle(
                        fontSize: 12,
                        color: inFlight
                            ? colors.onTertiaryContainer
                            : colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(value: inFlight, onChanged: (_) => onToggle()),
            ],
          ),
        ),
      ),
    );
  }
}

/// O microfone foi aberto pelo fone, não pelo dedo.
///
/// Precisa existir porque o botão da tela não muda de cor nesse caso: quem
/// está gravando é outro caminho, e sem este aviso o piloto fala achando que
/// não está gravando, ou pior, não fala achando que está.
class _GestureBar extends StatelessWidget {
  const _GestureBar();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Container(
      width: double.infinity,
      color: colors.error,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Icon(Icons.headset_mic, color: colors.onError, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'GRAVANDO PELO GESTO — fecha em 5 s, ou no próximo toque',
              style: TextStyle(
                color: colors.onError,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
