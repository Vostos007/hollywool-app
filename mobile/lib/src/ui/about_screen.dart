import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../update/update_banner.dart';
import '../update/updater.dart';

/// "О приложении": version, build and a "check for updates" button that is always there,
/// so the user can see whether the installed build is the latest one.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key, required this.updater});

  final Updater updater;

  static String channelName(String store) => switch (store) {
    'direct' => 'тестовая сборка',
    'play' => 'Google Play',
    'rustore' => 'RuStore',
    'appstore' => 'App Store',
    _ => store,
  };

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('О приложении')),
      body: ListenableBuilder(
        listenable: updater,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('Версия'),
              subtitle: Text('${AppConfig.versionName} (сборка ${updater.currentBuild})', key: const Key('version')),
            ),
            ListTile(
              leading: const Icon(Icons.store_outlined),
              title: const Text('Откуда установлено'),
              subtitle: Text(channelName(AppConfig.store)),
            ),
            if (AppConfig.demoMode)
              const ListTile(
                leading: Icon(Icons.science_outlined),
                title: Text('Каталог'),
                subtitle: Text('Тестовый: товары и цены выдуманы'),
              ),
            const Divider(),
            if (updater.enabled) ...[
              ListTile(
                leading: const Icon(Icons.system_update),
                title: const Text('Обновления'),
                subtitle: Text(_status(), key: const Key('update-status')),
              ),
              if (updater.stage != UpdateStage.idle) UpdateBanner(updater: updater),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: FilledButton.icon(
                  key: const Key('check-updates'),
                  onPressed: updater.checking || updater.stage == UpdateStage.downloading
                      ? null
                      : () => updater.check(manual: true),
                  icon: updater.checking
                      ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.refresh),
                  label: Text(updater.checking ? 'Проверяю…' : 'Проверить обновления'),
                ),
              ),
            ] else
              ListTile(
                leading: const Icon(Icons.system_update),
                title: const Text('Обновления'),
                subtitle: Text(
                  'Приложение обновляет ${channelName(AppConfig.store)}. Включите автообновление в настройках магазина.',
                  style: t.bodyMedium,
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _status() {
    if (updater.checking) return 'Проверяю…';
    final m = updater.available;
    if (m != null) return 'Доступна версия ${m.version} (сборка ${m.build})';
    if (updater.lastCheckFailed) return 'Не удалось проверить: нет связи с сервером обновлений';
    if (updater.upToDate) return 'У вас последняя версия';
    return 'Ещё не проверяли';
  }
}
