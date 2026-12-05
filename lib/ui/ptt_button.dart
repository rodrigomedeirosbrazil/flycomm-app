import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Apertar e segurar. Grande de propósito: é operado em voo, às vezes de luva.
class PttButton extends StatefulWidget {
  const PttButton({
    super.key,
    required this.onPress,
    required this.onRelease,
    this.enabled = true,
  });

  final Future<void> Function() onPress;
  final Future<void> Function() onRelease;
  final bool enabled;

  @override
  State<PttButton> createState() => _PttButtonState();
}

class _PttButtonState extends State<PttButton> {
  bool _held = false;

  /// O aperto em andamento: vibração, bipe de "pode falar" e arranque do
  /// gravador, que somam perto de um segundo.
  Future<void>? _pressing;

  /// `_held` vira verdadeiro antes de qualquer `await`: uma soltura que chegue
  /// enquanto a vibração ainda não voltou precisa encontrar o botão apertado,
  /// senão volta sem fazer nada e o aperto abre o microfone sozinho.
  Future<void> _press() async {
    if (!widget.enabled || _held) return;
    setState(() => _held = true);

    try {
      await (_pressing = _startPress());
    } catch (error, stack) {
      // O mesmo destino que o erro já tinha — o log — mas declarado: deixado
      // escapar, ele chegava à zona como erro sem dono.
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'ptt_button',
        context: ErrorDescription('ao abrir o microfone pelo botão da tela'),
      ));
    }
  }

  Future<void> _startPress() async {
    // Seguro porque `pressPtt` toca o aviso de "pode falar" **até o fim**
    // antes de abrir a captura: o motor de vibração para antes de o microfone
    // existir, e não entra na gravação.
    await HapticFeedback.heavyImpact();
    await widget.onPress();
  }

  /// Espera o aperto terminar antes de soltar, e isto sustenta peso.
  ///
  /// O `pressPtt` só chama `recorder.start()` depois do bipe de "pode falar",
  /// perto de um segundo depois do toque. Um toque mais curto que isso soltava
  /// na hora: o `releasePtt` parava um gravador que ainda não tinha começado,
  /// e o começo que vinha em seguida ficava aberto sem ninguém para fechar —
  /// o botão em "FALANDO" e um segmento subindo a cada 5 s. Foi a gravação de
  /// uns 50 s em produção, em 04/12, que só parou ao sair da sala.
  ///
  /// É o mesmo cuidado do `GesturePtt._finish` com o `_starting`.
  Future<void> _release() async {
    if (!_held) return;
    setState(() => _held = false);

    final pressing = _pressing;
    _pressing = null;
    try {
      await pressing;
    } catch (_) {
      // O microfone não abriu, e quem apertou já recebeu o erro e o bipe de
      // falha. Soltar agora tocaria o bipe de "acabou" por cima, desmentindo-o.
      return;
    }

    await HapticFeedback.lightImpact();
    await widget.onRelease();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return GestureDetector(
      onTapDown: (_) => _press(),
      onTapUp: (_) => _release(),
      onTapCancel: _release,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        height: 140,
        decoration: BoxDecoration(
          color: !widget.enabled
              ? colors.surfaceContainerHighest
              : _held
                  ? colors.error
                  : colors.primary,
          borderRadius: BorderRadius.circular(24),
        ),
        alignment: Alignment.center,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              _held ? Icons.mic : Icons.mic_none,
              size: 44,
              color: colors.onPrimary,
            ),
            const SizedBox(height: 8),
            Text(
              _held ? 'FALANDO' : 'SEGURE PARA FALAR',
              style: TextStyle(
                color: colors.onPrimary,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
