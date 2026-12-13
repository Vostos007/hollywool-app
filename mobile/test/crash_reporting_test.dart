import 'package:flutter_test/flutter_test.dart';
import 'package:hollywool/src/monitoring/crash_reporting.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('without an API key monitoring stays off and reporting is a no-op', () async {
    await CrashReporting.start(apiKey: '');
    expect(CrashReporting.active, isFalse);
    await CrashReporting.reportError(StateError('x'), StackTrace.current);
  });
}
