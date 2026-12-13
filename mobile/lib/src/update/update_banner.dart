import 'package:material_ui/material_ui.dart';

import 'updater.dart';

/// Card at the top of the catalog when a newer test build is out.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, required this.updater});

  final Updater updater;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final m = updater.available;
        if (m == null || updater.stage == UpdateStage.idle) return const SizedBox.shrink();
        final t = Theme.of(context).textTheme;
        final (String text, String? action) = switch (updater.stage) {
          UpdateStage.available => ('Доступна новая версия ${m.version} (сборка ${m.build})', 'Обновить'),
          UpdateStage.downloading => ('Загружаю обновление… ${(updater.progress * 100).round()}%', null),
          UpdateStage.readyToInstall => ('Обновление загружено', 'Установить'),
          UpdateStage.needsPermission => (
            'Разрешите установку обновлений в настройках и вернитесь в приложение',
            'Открыть',
          ),
          UpdateStage.failed => ('Не получилось обновить: ${updater.error}', 'Ещё раз'),
          UpdateStage.idle => ('', null),
        };
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Card(
            color: Theme.of(context).colorScheme.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.system_update),
                      const SizedBox(width: 10),
                      Expanded(child: Text(text, style: t.bodyMedium)),
                      if (action != null) TextButton(onPressed: updater.downloadAndInstall, child: Text(action)),
                    ],
                  ),
                  if (updater.stage == UpdateStage.downloading)
                    Padding(
                      padding: const EdgeInsets.only(top: 8, right: 6),
                      child: LinearProgressIndicator(value: updater.progress > 0 ? updater.progress : null),
                    ),
                  if (m.notes.isNotEmpty && updater.stage == UpdateStage.available)
                    Padding(
                      padding: const EdgeInsets.only(top: 4, left: 34),
                      child: Text(m.notes, style: t.bodySmall, maxLines: 3, overflow: TextOverflow.ellipsis),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
