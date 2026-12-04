import 'package:flutter/material.dart';

import '../update/update_controller.dart';

const _uploadsMessage = 'Ainda há mensagens subindo. Tente de novo em instantes.';

String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

/// "Atualizar": permissão (se faltar), download em diálogo modal, conferência.
/// Roda só como resposta a um toque em "Minhas salas" ou na Configuração.
Future<void> runUpdate(BuildContext context, UpdateController c) async {
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final s = c.state;
  if (s is! Available) return;

  if (c.blockedByUploads) {
    messenger.showSnackBar(const SnackBar(content: Text(_uploadsMessage)));
    return;
  }

  if (!await c.canInstall()) {
    if (!context.mounted) return;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: const Text('O Android precisa que você autorize o flycomm a '
            'instalar atualizações. É só desta vez.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continuar'),
          ),
        ],
      ),
    );
    if (go != true) return;
  }

  // O diálogo de download só abre quando o download começa: antes disso o
  // piloto está na tela de permissão do Android.
  var dialogOpen = false;
  void openDialogWhenDownloading() {
    if (dialogOpen || c.state is! Downloading || !context.mounted) return;
    dialogOpen = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DownloadDialog(controller: c),
    );
  }

  c.addListener(openDialogWhenDownloading);
  UpdateRefusal? refusal;
  Object? error;
  try {
    refusal = await c.startUpdate();
  } catch (e) {
    error = e;
  } finally {
    c.removeListener(openDialogWhenDownloading);
  }
  if (dialogOpen) navigator.pop();

  switch (refusal) {
    case UpdateRefusal.uploadsPending:
      messenger.showSnackBar(const SnackBar(content: Text(_uploadsMessage)));
      return;
    case UpdateRefusal.permissionDenied:
      return;
    case null:
      break;
  }
  if (error != null) {
    messenger.showSnackBar(SnackBar(
      content: Text(error is ApkCorrupted
          ? 'O download veio corrompido. Tente de novo.'
          : 'O download parou. Tente de novo.'),
    ));
    return;
  }
  if (c.state is! ReadyToInstall || !context.mounted) return;

  if (c.blockedByUploads) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        content: const Text(
            'Baixada. Instale quando as mensagens terminarem de subir.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    return;
  }

  final now = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      content: const Text('Baixada.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Depois'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Instalar agora'),
        ),
      ],
    ),
  );
  if (now == true && context.mounted) await runInstall(context, c);
}

/// "Instalar": entrega o APK baixado ao instalador do sistema.
Future<void> runInstall(BuildContext context, UpdateController c) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final refusal = await c.install();
    if (refusal == UpdateRefusal.uploadsPending) {
      messenger.showSnackBar(const SnackBar(content: Text(_uploadsMessage)));
    }
  } catch (_) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Não deu para abrir o instalador.')),
    );
  }
}

class _DownloadDialog extends StatelessWidget {
  const _DownloadDialog({required this.controller});

  final UpdateController controller;

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final s = controller.state;
            if (s is! Downloading) return const SizedBox.shrink();
            return AlertDialog(
              title: Text('Baixando ${s.release.tag}'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LinearProgressIndicator(
                    value: s.total > 0 ? s.received / s.total : null,
                  ),
                  const SizedBox(height: 8),
                  Text('${_mb(s.received)} de ${_mb(s.total)} MB'),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: controller.cancelDownload,
                  child: const Text('Cancelar'),
                ),
              ],
            );
          },
        ),
      );
}
