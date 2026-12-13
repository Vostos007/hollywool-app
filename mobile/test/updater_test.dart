import 'dart:io';

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hollywool/src/update/updater.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  http.Client manifestClient(int build) => MockClient((req) async {
    return http.Response.bytes(
      utf8.encode(
        jsonEncode({'build': build, 'version': '0.1.0', 'apkUrl': 'https://example.invalid/a.apk', 'sha256': 'ab'}),
      ),
      200,
    );
  });

  test('offers an update only when the published build is newer', () async {
    final newer = Updater(
      client: manifestClient(42),
      manifestUrl: 'https://example.invalid/u.json',
      currentBuild: 41,
      enabled: true,
    );
    await newer.check();
    expect(newer.stage, UpdateStage.available);
    expect(newer.available!.build, 42);

    final same = Updater(
      client: manifestClient(41),
      manifestUrl: 'https://example.invalid/u.json',
      currentBuild: 41,
      enabled: true,
    );
    await same.check();
    expect(same.stage, UpdateStage.idle);
  });

  test('network errors never break the app', () async {
    final u = Updater(
      client: MockClient((_) async => throw http.ClientException('offline')),
      manifestUrl: 'https://example.invalid/u.json',
      currentBuild: 1,
      enabled: true,
    );
    await u.check();
    expect(u.stage, UpdateStage.idle);
  });

  test('disabled updater does nothing', () async {
    var calls = 0;
    final u = Updater(
      client: MockClient((_) async {
        calls++;
        return http.Response('{}', 200);
      }),
      manifestUrl: '',
      currentBuild: 1,
      enabled: false,
    );
    await u.check();
    expect(calls, 0);
  });

  test('asks for install permission before downloading', () async {
    const channel = MethodChannel('test/updater');
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return call.method == 'canInstall' ? false : null;
    });
    final u = Updater(
      client: manifestClient(5),
      channel: channel,
      manifestUrl: 'https://example.invalid/u.json',
      currentBuild: 1,
      enabled: true,
    );
    await u.check();
    await u.downloadAndInstall();
    expect(u.stage, UpdateStage.needsPermission);
    expect(calls, ['canInstall', 'openInstallSettings']);
  });

  test('rejects an APK with a wrong checksum', () async {
    const channel = MethodChannel('test/updater2');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'canInstall' => true,
        'updatesDir' => Directory.systemTemp.createTempSync('upd').path,
        _ => null,
      };
    });
    final client = MockClient((req) async {
      if (req.url.path.endsWith('.json')) {
        return http.Response(
          jsonEncode({'build': 9, 'version': '0.1.0', 'apkUrl': 'https://example.invalid/a.apk', 'sha256': '00'}),
          200,
        );
      }
      return http.Response('not really an apk', 200);
    });
    final u = Updater(
      client: client,
      channel: channel,
      manifestUrl: 'https://example.invalid/u.json',
      currentBuild: 1,
      enabled: true,
    );
    await u.check();
    await u.downloadAndInstall();
    expect(u.stage, UpdateStage.failed);
  });
}
