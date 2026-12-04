import 'package:flutter/material.dart';

import '../update/update_controller.dart';
import 'update_flow.dart';

/// Aviso de versão nova no topo de "Minhas salas". Só observa o controller:
/// quem muda o estado é o toque do piloto em [runUpdate] / [runInstall].
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, required this.controller});

  final UpdateController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final s = controller.state;
          if (controller.dismissed) return const SizedBox.shrink();
          final String tag;
          final String detail;
          final String action;
          final VoidCallback onAction;
          switch (s) {
            case Available():
              tag = s.release.tag;
              final installed = controller.installed;
              final mb = (s.release.sizeBytes / (1024 * 1024)).round();
              detail = '${installed == null ? '' : 'Você está na '
                  '${installed.versionName}. '}≈ $mb MB.';
              action = 'Atualizar';
              onAction = () => runUpdate(context, controller);
            case ReadyToInstall():
              tag = s.release.tag;
              detail = 'Baixada.';
              action = 'Instalar';
              onAction = () => runInstall(context, controller);
            case UpToDate() || Downloading():
              return const SizedBox.shrink();
          }
          return Material(
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Versão nova disponível: $tag',
                      style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(detail),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: controller.dismiss,
                        child: const Text('Agora não'),
                      ),
                      FilledButton(onPressed: onAction, child: Text(action)),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      );
}
