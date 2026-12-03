import 'package:flutter_test/flutter_test.dart';
import 'package:flycomm/room/budgets.dart';

void main() {
  // Corpo real de GET /config, copiado da resposta do servidor.
  const payload = {
    'budgets': {
      'playback_deadline_ms': 30000,
      'radio_relay_deadline_ms': 10000,
      'delivery_deadline_ms': 1800000,
      'segment_max_ms': 5000,
      'catchup_window_ms': 1800000,
      'blob_ttl_ms': 1800000,
      'gesture_talk_max_ms': 30000,
      'audio_bitrate_bps': 24000,
    },
    'frequency_bands': [
      {'min_hz': 136000000, 'max_hz': 174000000},
      {'min_hz': 400000000, 'max_hz': 470000000},
    ],
    'server_time': '2026-09-13T16:02:13.690074Z',
  };

  test('lê os seis orçamentos como Duration', () {
    final config = ServerConfig.fromJson(payload);

    expect(config.budgets.playbackDeadline, const Duration(seconds: 30));
    expect(config.budgets.radioRelayDeadline, const Duration(seconds: 10));
    expect(config.budgets.deliveryDeadline, const Duration(minutes: 30));
    expect(config.budgets.segmentMax, const Duration(seconds: 5));
    expect(config.budgets.catchupWindow, const Duration(minutes: 30));
    expect(config.budgets.blobTtl, const Duration(minutes: 30));
  });

  test('lê o teto do gesto e a taxa de bits do áudio', () {
    final config = ServerConfig.fromJson(payload);

    expect(config.budgets.gestureTalkMax, const Duration(seconds: 30));
    expect(config.budgets.audioBitRate, 24000);
  });

  test('os três orçamentos de 30 minutos', () {
    final budgets = ServerConfig.fromJson(payload).budgets;

    expect(budgets.deliveryDeadline, const Duration(minutes: 30));
    expect(budgets.catchupWindow, const Duration(minutes: 30));
    expect(budgets.blobTtl, const Duration(minutes: 30));
  });

  test('server_time vira DateTime em UTC, com microssegundos', () {
    final config = ServerConfig.fromJson(payload);

    expect(config.serverTime.isUtc, isTrue);
    expect(config.serverTime.microsecondsSinceEpoch % 1000, 74);
  });
}
