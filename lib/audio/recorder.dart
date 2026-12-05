import 'dart:async';
import 'dart:typed_data';

import 'package:audio_session/audio_session.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';

import '../trace.dart';
import 'aac_encoder.dart';
import 'aac_segmenter.dart';
import 'adts.dart';
import 'audio_format.dart';
import 'wav.dart';

/// Um segmento fechado, pronto para subir.
class CapturedSegment {
  const CapturedSegment({
    required this.id,
    required this.burstId,
    required this.index,
    required this.durationMs,
    required this.capturedAt,
    required this.audioBytes,
    required this.format,
  });

  final String id;
  final String burstId;
  final int index;
  final int durationMs;
  final DateTime capturedAt;

  /// The segment as it goes on the wire and into the history: concatenated ADTS
  /// frames for [AudioFormat.aac].
  final Uint8List audioBytes;
  final String format;
}

/// Captures 16-bit 16 kHz PCM as a stream, encodes it to AAC-LC and cuts it
/// into segments.
///
/// Captures PCM once, and AAC is a copy encoded from it by our own native code
/// (spec of 2026-12-03, section 3.5). The `record` package does not hand out
/// PCM and AAC from the same capture, and two simultaneous captures are not
/// reliable. The PCM stays necessary for three things: detecting a microphone
/// that returns silence without an error, the open microphone during a flight
/// on iOS, which decides what becomes a message from the stream, and VOX.
///
/// One encoder session per speech burst, never one per segment: the codec adds
/// priming silence at the start of every session. A segment closes on a frame
/// boundary, so the cut is in the metadata and never in the audio.
class PttRecorder {
  PttRecorder({
    required this.segmentMax,
    required this.bitRate,
    required DateTime Function() serverNow,
    AudioRecorder? recorder,
    AacEncoder? encoder,
    Future<void> Function()? activateSession,
  })  : _serverNow = serverNow,
        _recorder = recorder ?? AudioRecorder(),
        _encoder = encoder ?? PlatformAacEncoder(),
        _activateSession = activateSession ?? _activateAudioSession;

  final Duration segmentMax;

  /// `audio_bitrate_bps` from GET /config.
  final int bitRate;
  final DateTime Function() _serverNow;
  final AudioRecorder _recorder;
  final AacEncoder _encoder;
  final Future<void> Function() _activateSession;

  static Future<void> _activateAudioSession() async =>
      (await AudioSession.instance).setActive(true);
  final _uuid = const Uuid();

  final _segments = StreamController<CapturedSegment>.broadcast();

  /// Os segmentos fechados, na ordem. Quem escuta sobe cada um assim que
  /// chega — a fala de 12 s já está subindo enquanto o piloto ainda fala.
  Stream<CapturedSegment> get segments => _segments.stream;

  StreamSubscription<Uint8List>? _subscription;
  AacSegmenter? _segmenter;
  String? _burstId;
  int _index = 0;
  bool _recording = false;

  /// PCM chunks enter the encoder one at a time, in arrival order. [stop] waits
  /// on this before flushing, so the last chunk is encoded before [finish].
  Future<void> _pending = Future<void>.value();

  /// Peak of the PCM fed since the last segment closed. Only for the trace.
  int _peak = 0;

  bool get isRecording => _recording;

  Future<bool> hasPermission() => _recorder.hasPermission();

  bool _sessionHandedOver = false;

  /// Tira a `AVAudioSession` das mãos do `record`.
  ///
  /// Por padrão o pacote chama `setCategory(.playAndRecord, options:
  /// [defaultToSpeaker, allowBluetooth, allowBluetoothA2DP])` a **cada**
  /// gravação, e nunca desfaz. São as opções padrão do `IosRecordConfig`, e o
  /// `allowBluetooth` delas é justamente o que mata o `MPRemoteCommandCenter`:
  /// depois do primeiro PTT, o gesto do fone parava de chegar para sempre.
  ///
  /// Não é uma opção de configuração da gravação, é uma segunda configuração
  /// de sessão competindo com a nossa — o mesmo defeito que a nota de
  /// `radioSessionConfiguration` descreve, uma camada mais fundo. Com isto, a
  /// sessão volta a ter dono único.
  ///
  /// Tem uma consequência que é fácil não ver: junto com a categoria, o
  /// `record` também parou de **ativar** a sessão — e gravar numa sessão
  /// inativa não grava, em silêncio. Por isso [start] ativa explicitamente.
  ///
  /// Só iOS: `record.ios` é nulo nas outras plataformas, e no Android nada
  /// disto se aplica — lá quem manda na sessão é o foco de áudio.
  Future<void> _handOverSession() async {
    if (_sessionHandedOver) return;
    _sessionHandedOver = true;

    await _recorder.ios?.manageAudioSession(false);
  }

  /// Start and stop run one at a time, in the order they were asked for.
  ///
  /// Both span several awaits, and the pilot does not wait for them: a quick tap
  /// releases the PTT while [start] is still opening the encoder, and a second
  /// press can arrive while [stop] is still flushing the first burst. Overlapped,
  /// a release during the start is a no-op (the mic stays open with nobody to
  /// close it) and a start during the flush has its fresh encoder session closed
  /// by the old burst's `finish`. Queued, each one sees the state the previous
  /// one left.
  Future<void> _lifecycle = Future<void>.value();

  Future<void> _serialized(Future<void> Function() operation) {
    final run = _lifecycle.then((_) => operation());
    _lifecycle = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  /// O piloto segurou o PTT.
  Future<void> start() => _serialized(_start);

  Future<void> _start() async {
    if (_recording) return;
    if (!await _recorder.hasPermission()) {
      throw StateError('sem permissão de microfone');
    }

    await _handOverSession();

    // O interruptor que o `record` acionava antes, e que ninguém mais aciona
    // fora de voo. Isto não é um segundo dono da sessão: a configuração
    // continua saindo de `radioSessionConfiguration`, e ativar é idempotente.
    await _activateSession();

    await _encoder.start(bitRate: bitRate);

    try {
      await _openCapture();
    } catch (_) {
      // The capture never opened (on iOS, a start from the background is
      // refused). Left as it is, `_recording` would stay true and every later
      // press would return at the top of [_start], silent, with the encoder
      // session still open.
      _recording = false;
      _segmenter = null;
      _burstId = null;
      try {
        await _encoder.finish();
      } catch (_) {
        // Nothing useful to do: the next `start` replaces the session anyway.
      }
      rethrow;
    }
  }

  Future<void> _openCapture() async {
    _burstId = _uuid.v4();
    _index = 0;
    _peak = 0;
    _pending = Future<void>.value();
    _segmenter = AacSegmenter(framesPerSegment: framesPerSegment(segmentMax));
    _recording = true;

    final stream = await _recorder.startStream(
      RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: sampleRate,
        numChannels: channels,

        // A fonte de áudio. `camcorder` no Android não é escolha estética:
        // é a única das seis testadas que captou voz no aparelho de bancada.
        //
        // Varredura num Galaxy A12 (MediaTek MT6765), seis gravações de 3 s
        // seguidas, mesma voz, mesma distância, num app isolado que só tinha
        // o pacote `record` — sem `audio_session`, sem player, sem flycomm:
        //
        //   fonte              taxa     pico    modulação   veredito
        //   defaultSource      16 kHz    388      0.257     ruído
        //   defaultSource      48 kHz    129      0.276     ruído
        //   mic              44,1 kHz    118      0.273     ruído
        //   unprocessed        48 kHz      6      0.040     mudo
        //   voiceRecognition   48 kHz     71      0.120     ruído
        //   camcorder          48 kHz  32767      0.887     FALA
        //
        // Não é diferença de grau, é a diferença entre ter voz e não ter. E o
        // padrão que o `camcorder` quebra explica o resto: todas as fontes que
        // falharam usam o microfone **principal**, e a que funcionou usa o
        // **secundário**, o de perto da câmera. O microfone principal deste
        // aparelho não entrega áudio.
        //
        // Por isso nenhum ajuste anterior adiantou. Foram testados e todos
        // falharam pelo mesmo motivo — mexiam no ganho de um sinal que não
        // existia: `autoGain` (+2 dB e mais chiado), `voiceCommunication`
        // (piorou para 146), captura a 48 kHz (piorou para 112), e ganho
        // digital nosso, que amplificou ruído. A subtração espectral não
        // recuperou nenhuma palavra — porque não havia palavra ali.
        //
        // ATENÇÃO ANTES DE GENERALIZAR: isto é uma medição em **um** aparelho,
        // que muito provavelmente tem o microfone principal defeituoso ou
        // obstruído. `camcorder` usa um microfone mais distante da boca e
        // afinado para captação ampla — não é a escolha certa para um rádio
        // num aparelho são. Antes de isto virar padrão de verdade, precisa
        // rodar a mesma varredura num segundo Android. O caminho honesto a
        // prazo é escolher a fonte medindo, não fixando: gravar, olhar o pico,
        // e cair para outra fonte se vier silêncio.
        androidConfig: AndroidRecordConfig(
          audioSource: AndroidAudioSource.camcorder,
        ),
      ),
    );

    _subscription = stream.listen(
      _onPcm,
      onError: (Object error, StackTrace stack) =>
          _segments.addError(error, stack),
    );
  }

  void _onPcm(Uint8List chunk) {
    final peak = peakAmplitudeOfPcm(chunk);
    if (peak > _peak) _peak = peak;

    _pending = _pending.then((_) => _encodeChunk(chunk));
  }

  Future<void> _encodeChunk(Uint8List chunk) async {
    try {
      _feed(await _encoder.encode(chunk));
    } catch (error, stack) {
      _segments.addError(error, stack);
    }
  }

  /// Hands encoded frames to the segmenter and emits every segment they close.
  void _feed(List<Uint8List> frames) {
    for (final closed in _segmenter!.add(frames)) {
      _emit(closed);
    }
  }

  /// O piloto soltou o PTT: fecha o último segmento, que é parcial.
  Future<void> stop() => _serialized(_stop);

  Future<void> _stop() async {
    if (!_recording) return;
    _recording = false;

    await _subscription?.cancel();
    _subscription = null;
    await _recorder.stop();

    // The last chunk may still be inside the encoder. It has to go in before
    // `finish`, or its frames would come out after the flush, out of order.
    await _pending;

    try {
      _feed(await _encoder.finish());
    } catch (error, stack) {
      _segments.addError(error, stack);
    }

    final tail = _segmenter?.close();
    if (tail != null && tail.isNotEmpty) _emit(tail);

    _segmenter = null;
    _burstId = null;
  }

  void _emit(List<Uint8List> frames) {
    final durationMs = durationMsOfFrames(frames.length);

    // O pico é a única coisa que distingue um segmento com fala de um segmento
    // mudo: duração e tamanho saem da contagem de bytes e são idênticos nos
    // dois casos. Sem isto, uma captura que não captou nada sobe com metadado
    // impecável e o defeito só aparece no ouvido de outra pessoa.
    trace('segmento $_index: ${durationMs}ms pico=$_peak/32768');
    _peak = 0;

    final builder = BytesBuilder(copy: false);
    for (final frame in frames) {
      builder.add(adtsFrame(frame));
    }

    _segments.add(CapturedSegment(
      id: _uuid.v4(),
      burstId: _burstId!,
      index: _index++,
      durationMs: durationMs,
      // "Quando isto foi dito", no relógio do servidor já corrigido: é a idade
      // da fala, e a única coisa que decide se ela toca (§2.1 da spec da
      // Fase 2). Não é só para o histórico, e o `created_at` não decide
      // frescor — com entrega atrasada ele mede a chegada, não a fala.
      //
      // Carimbado no **fechamento** do segmento, então a fala parece até
      // `segment_max_ms` mais nova do que o seu começo. A spec não diz qual
      // ponta do segmento vale; mudar isso é decisão de contrato, no `flycomm`.
      capturedAt: _serverNow(),
      audioBytes: builder.takeBytes(),
      format: AudioFormat.aac,
    ));
  }

  Future<void> dispose() async {
    await stop();
    await _recorder.dispose();
    await _segments.close();
  }
}
