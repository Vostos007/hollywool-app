import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hollywool/src/ui/about_screen.dart';
import 'package:hollywool/src/ui/catalog_screen.dart';
import 'package:hollywool/src/ui/theme.dart';
import 'package:hollywool/src/update/updater.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

Updater _updater({required int published, int current = 3, bool offline = false}) => Updater(
  client: MockClient((_) async {
    if (offline) throw http.ClientException('offline');
    return http.Response(
      jsonEncode({'build': published, 'version': '0.1.0', 'apkUrl': 'https://example.invalid/a.apk', 'sha256': 'ab'}),
      200,
    );
  }),
  manifestUrl: 'https://example.invalid/u.json',
  currentBuild: current,
  enabled: true,
);

Widget _app(Widget home) => MaterialApp(theme: buildTheme(), home: home);

String _status(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('update-status'))).data!;

void main() {
  testWidgets('shows the build and says when it is the latest one', (tester) async {
    final u = _updater(published: 3);
    await tester.pumpWidget(_app(AboutScreen(updater: u)));
    expect(find.textContaining('сборка 3'), findsWidgets);
    expect(_status(tester), 'Ещё не проверяли');
    await tester.tap(find.byKey(const Key('check-updates')));
    await tester.pumpAndSettle();
    expect(_status(tester), 'У вас последняя версия');
  });

  testWidgets('offers the update when a newer build is published', (tester) async {
    final u = _updater(published: 7);
    await tester.pumpWidget(_app(AboutScreen(updater: u)));
    await tester.tap(find.byKey(const Key('check-updates')));
    await tester.pumpAndSettle();
    expect(_status(tester), contains('сборка 7'));
    expect(find.text('Обновить'), findsOneWidget);
  });

  testWidgets('says so when the update server cannot be reached', (tester) async {
    final u = _updater(published: 7, offline: true);
    await tester.pumpWidget(_app(AboutScreen(updater: u)));
    await tester.tap(find.byKey(const Key('check-updates')));
    await tester.pumpAndSettle();
    expect(_status(tester), startsWith('Не удалось проверить'));
  });

  testWidgets('the catalog header opens the about screen', (tester) async {
    final u = _updater(published: 3);
    await tester.pumpWidget(_app(CatalogScreen(repository: demoRepository(), updater: u)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('about')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('check-updates')), findsOneWidget);
  });
}
