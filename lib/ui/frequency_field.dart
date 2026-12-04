import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Campo de frequência em 6 caixas, como num app de autenticação.
///
/// Por dentro é **um único** [TextField] invisível por cima das caixas
/// desenhadas. Com seis campos, apagar numa caixa vazia não gera `onChanged`
/// no Android, e colar `148.180` cairia inteiro numa caixa só.
class FrequencyField extends StatefulWidget {
  const FrequencyField({
    super.key,
    required this.onCompleted,
    this.onChanged,
  });

  /// Recebe os 6 dígitos assim que o sexto é digitado.
  final ValueChanged<String> onCompleted;

  /// Recebe os dígitos a cada mudança, completos ou não.
  final ValueChanged<String>? onChanged;

  @override
  State<FrequencyField> createState() => _FrequencyFieldState();
}

class _FrequencyFieldState extends State<FrequencyField> {
  static const _length = 6;

  final _controller = TextEditingController();
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed(String value) {
    setState(() {});
    widget.onChanged?.call(value);
    if (value.length == _length) widget.onCompleted(value);
  }

  Widget _box(BuildContext context, int index) {
    final text = _controller.text;
    final theme = Theme.of(context);
    final isNext = _focus.hasFocus && index == text.length && index < _length;
    return Container(
      width: 40,
      height: 52,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        border: Border.all(
          color: isNext ? theme.colorScheme.primary : theme.dividerColor,
          width: isNext ? 2 : 1,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        index < text.length ? text[index] : '',
        style: theme.textTheme.headlineSmall,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final boxes = <Widget>[
      for (var i = 0; i < _length; i++) ...[
        if (i == 3)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: Text('.', style: TextStyle(fontSize: 24)),
          ),
        if (i > 0 && i != 3) const SizedBox(width: 6),
        _box(context, i),
      ],
    ];
    return Stack(
      alignment: Alignment.center,
      children: [
        Row(mainAxisSize: MainAxisSize.min, children: boxes),
        Positioned.fill(
          child: TextField(
            controller: _controller,
            focusNode: _focus,
            autofocus: true,
            keyboardType: TextInputType.number,
            autofillHints: null,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(_length),
            ],
            showCursor: false,
            enableInteractiveSelection: false,
            style: const TextStyle(color: Colors.transparent),
            decoration: const InputDecoration(
              border: InputBorder.none,
              counterText: '',
            ),
            onChanged: _changed,
          ),
        ),
      ],
    );
  }
}
