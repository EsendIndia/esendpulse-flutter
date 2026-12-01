// Every call the SDK makes, against a real apps/api, so the request shapes are
// checked by the server's own validation rather than by a fake.
//
// Skipped unless pointed at a stack. The key is read from a file so it never
// sits on a command line:
//
//   ESENDPULSE_HOST=http://localhost:4000 ESENDPULSE_KEY_FILE=/path/to/pk.txt \
//     flutter test test/live_api_test.dart
import 'dart:io';

import 'package:esendpulse/esendpulse.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  final host = Platform.environment['ESENDPULSE_HOST'];
  final keyFile = Platform.environment['ESENDPULSE_KEY_FILE'];
  final skip = host == null || keyFile == null ? 'set ESENDPULSE_HOST and ESENDPULSE_KEY_FILE' : null;

  test('the API accepts every request the SDK makes', () async {
    final dir = await Directory.systemTemp.createTemp('esendpulse_live');
    final client = EsendPulse.start(EsendPulseConfig(
      key: File(keyFile!).readAsStringSync().trim(),
      host: host!,
      flushInterval: const Duration(hours: 1),
      storageDirectory: dir,
    ));
    await client.ready;
    final user = 'flutter-check-${DateTime.now().millisecondsSinceEpoch}';

    client.track('flutter_sdk_check', {'step': 'anonymous', 'at': DateTime.now()});
    expect(await client.registerPushToken('flutter-check-token-$user'), isTrue);
    client.identify(user, {'plan': 'pro'});
    client.track('flutter_sdk_check', {'step': 'identified'});
    await client.flush();

    final page = await client.inbox(limit: 5);
    expect(page, isNotNull, reason: 'GET /v1/inbox');
    expect(await client.inboxCategories(), isNotNull, reason: 'GET /v1/inbox/categories');
    expect(await client.markInboxRead(), isTrue, reason: 'POST /v1/inbox/read');
    expect(await client.syncInAppMessages(), 0, reason: 'GET /v1/inapp');
    expect(await client.remoteConfig({'fallback': true}), containsPair('fallback', true));
    expect(await client.subscriptions(), isNotNull, reason: 'GET /v1/subscriptions');
    expect(await client.nativeUnits('home'), isNotNull, reason: 'GET /v1/native-display');

    client.geofencing.enable();
    await client.geofencing.onLocation(latitude: 19.076, longitude: 72.8777, accuracy: 20);
    expect(client.geofencing.isEnabled, isTrue);

    stdout.writeln('external_id=$user anonymous_id=${client.anonymousId}');
    await client.dispose();
    await dir.delete(recursive: true);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 1)));
}
