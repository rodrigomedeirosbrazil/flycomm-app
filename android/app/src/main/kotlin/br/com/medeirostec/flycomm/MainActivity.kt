package br.com.medeirostec.flycomm

import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine

// `AudioServiceActivity` e não `FlutterActivity`: é dela que vem o código que
// liga esta activity ao `FlutterEngine` compartilhado do audio_service. Sem
// isso o serviço sobe com um engine próprio, e os callbacks de botão de mídia
// nunca encontram o nosso handler.
class MainActivity : AudioServiceActivity() {
    private var aacEncoder: AacEncoderChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        // `super` first: it is what wires the audio_service.
        super.configureFlutterEngine(flutterEngine)
        aacEncoder = AacEncoderChannel(flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        aacEncoder?.dispose()
        aacEncoder = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
