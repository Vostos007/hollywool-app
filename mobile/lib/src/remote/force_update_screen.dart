import 'package:material_ui/material_ui.dart';

import '../update/updater.dart';

/// Shown instead of the app when this version is older than the minimal supported one
/// (GET /v1/config → minSupportedVersion). The test build updates itself in one tap;
/// store builds send the user to the store they installed from.
class ForceUpdateScreen extends StatelessWidget {
  const ForceUpdateScreen({super.key, required this.updater});

  final Updater updater;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.system_update, size: 56),
              const SizedBox(height: 16),
              Text('Обновите приложение', style: t.headlineSmall, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text(
                updater.enabled
                    ? 'Эта версия устарела и больше не работает с магазином. Установите новую — это займёт минуту.'
                    : 'Эта версия устарела и больше не работает с магазином. '
                          'Обновите Hollywool в магазине приложений, откуда вы его установили.',
                style: t.bodyMedium,
                textAlign: TextAlign.center,
              ),
              if (updater.enabled) ...[
                const SizedBox(height: 24),
                ListenableBuilder(
                  listenable: updater,
                  builder: (context, _) => FilledButton(
                    key: const ValueKey('force-update'),
                    onPressed: updater.stage == UpdateStage.downloading ? null : () => _update(),
                    child: Text(
                      updater.stage == UpdateStage.downloading
                          ? 'Загружаю… ${(updater.progress * 100).round()}%'
                          : 'Обновить',
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _update() async {
    if (updater.available == null) await updater.check(manual: true);
    await updater.downloadAndInstall();
  }
}
