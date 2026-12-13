import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hollywool/main.dart';
import 'package:hollywool/src/data/cart_controller.dart';
import 'package:hollywool/src/data/cart_repository.dart';
import 'package:hollywool/src/remote/force_update_screen.dart';
import 'package:hollywool/src/remote/remote_config.dart';
import 'package:hollywool/src/update/updater.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

RemoteConfig _config(Object body, {int status = 200, String appVersion = '1.2.0', List<Uri>? calls}) => RemoteConfig(
  baseUrl: 'https://bff.test/api',
  platform: 'android',
  appVersion: appVersion,
  client: MockClient((req) async {
    calls?.add(req.url);
    return http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});
  }),
);

void main() {
  test('compareVersions is numeric', () {
    expect(compareVersions('1.2.10', '1.10.0'), -1);
    expect(compareVersions('2.0.0', '1.99.99'), 1);
    expect(compareVersions('1.2', '1.2.0'), 0);
  });

  test('reads flags and asks with platform and version', () async {
    final calls = <Uri>[];
    final c = _config({
      'minSupportedVersion': '1.0.0',
      'latestVersion': '1.3.0',
      'features': {'checkout': true, 'dyeLot': false},
    }, calls: calls);
    await c.refresh();
    expect(calls.single.toString(), 'https://bff.test/api/v1/config?platform=android&appVersion=1.2.0');
    expect(c.isOn('checkout'), isTrue);
    expect(c.isOn('dyeLot'), isFalse);
    expect(c.isOn('unknown'), isFalse);
    expect(c.updateRequired, isFalse);
  });

  test('older than minSupportedVersion requires an update', () async {
    final c = _config({'minSupportedVersion': '1.3.0', 'features': <String, bool>{}});
    await c.refresh();
    expect(c.updateRequired, isTrue);
  });

  test('server error keeps the last known config', () async {
    var fail = false;
    final c = RemoteConfig(
      baseUrl: 'https://bff.test',
      platform: 'ios',
      appVersion: '1.0.0',
      client: MockClient((_) async {
        if (fail) return http.Response('oops', 500);
        return http.Response(
          jsonEncode({
            'minSupportedVersion': '1.0.0',
            'features': {'checkout': true},
          }),
          200,
        );
      }),
    );
    await c.refresh();
    fail = true;
    await c.refresh();
    expect(c.isOn('checkout'), isTrue);
  });

  test('demo mode (no server) is off and never forces an update', () async {
    final c = RemoteConfig(baseUrl: '', appVersion: '0.0.1', platform: 'android');
    await c.refresh();
    expect(c.enabled, isFalse);
    expect(c.updateRequired, isFalse);
    expect(c.isOn('checkout', fallback: true), isTrue);
  });

  testWidgets('store build: force update screen points to the store', (tester) async {
    await tester.pumpWidget(MaterialApp(home: ForceUpdateScreen(updater: Updater(enabled: false))));
    expect(find.text('Обновите приложение'), findsOneWidget);
    expect(find.textContaining('магазине приложений'), findsOneWidget);
    expect(find.byKey(const ValueKey('force-update')), findsNothing);
  });

  testWidgets('test build: force update screen has the update button', (tester) async {
    await tester.pumpWidget(MaterialApp(home: ForceUpdateScreen(updater: Updater(enabled: true))));
    expect(find.byKey(const ValueKey('force-update')), findsOneWidget);
  });

  testWidgets('update gate covers screens already pushed on the navigator', (tester) async {
    var min = '0.1.0';
    final config = RemoteConfig(
      baseUrl: 'https://bff.test',
      platform: 'android',
      appVersion: '1.0.0',
      client: MockClient((_) async => http.Response(jsonEncode({'minSupportedVersion': min, 'features': {}}), 200)),
    );
    final catalog = demoRepository();
    await tester.pumpWidget(
      HollywoolApp(
        repository: catalog,
        updater: Updater(enabled: false),
        cart: CartController(LocalCartRepository(catalog, store: MemoryStore())),
        remoteConfig: config,
      ),
    );
    await tester.pumpAndSettle();
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('open screen')))));
    await tester.pumpAndSettle();
    expect(find.text('open screen'), findsOneWidget);

    min = '2.0.0';
    await tester.runAsync(config.refresh);
    await tester.pumpAndSettle();
    expect(find.byType(ForceUpdateScreen), findsOneWidget);
    expect(find.text('open screen'), findsNothing);
  });
}
