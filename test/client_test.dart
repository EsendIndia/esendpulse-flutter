import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:esendpulse/esendpulse.dart';
import 'package:esendpulse/src/inapp_host.dart';
import 'package:flutter_test/flutter_test.dart';

/// A stand-in for apps/api: records every request, answers what it is told.
class FakeApi {
  late HttpServer _server;
  final requests = <Recorded>[];
  int Function(String path) status = (_) => 200;
  Map<String, Object?> Function(String path, Map<String, String> query) reply = (_, __) => {};

  String get host => 'http://127.0.0.1:${_server.port}';

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) async {
      final text = await utf8.decoder.bind(request).join();
      requests.add(Recorded(
        request.method,
        request.uri.path,
        request.uri.queryParameters,
        text.isEmpty ? null : jsonDecode(text),
        request.headers,
      ));
      request.response
        ..statusCode = status(request.uri.path)
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(reply(request.uri.path, request.uri.queryParameters)));
      await request.response.close();
    });
  }

  Future<void> stop() => _server.close(force: true);

  List<Recorded> to(String path) => requests.where((r) => r.path == path).toList();
}

class Recorded {
  Recorded(this.method, this.path, this.query, this.body, this.headers);
  final String method;
  final String path;
  final Map<String, String> query;
  final dynamic body;
  final HttpHeaders headers;
}

class FakePresenter implements InAppPresenter {
  final shown = <InAppMessage>[];
  void Function(InAppOutcome, String?)? last;

  @override
  bool present(InAppMessage message, void Function(InAppOutcome outcome, String? value) onOutcome) {
    shown.add(message);
    last = onOutcome;
    onOutcome(InAppOutcome.shown, null);
    return true;
  }
}

/// Until [check] holds, or fail after two seconds.
Future<void> eventually(bool Function() check) async {
  for (var i = 0; i < 200; i++) {
    if (check()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('condition never became true');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late FakeApi api;
  late Directory dir;

  EsendPulse start({String key = 'pk_test_abc', int batch = 20, String? host}) => EsendPulse.start(
        EsendPulseConfig(
          key: key,
          host: host ?? api.host,
          maxBatchSize: batch,
          flushInterval: const Duration(hours: 1),
          storageDirectory: dir,
        ),
      );

  setUp(() async {
    api = FakeApi();
    await api.start();
    dir = await Directory.systemTemp.createTemp('esendpulse_test');
  });

  tearDown(() async {
    await EsendPulse.maybeInstance?.dispose();
    InAppHost.current = null;
    await api.stop();
    await dir.delete(recursive: true);
  });

  test('a secret key is refused and nothing is sent', () async {
    expect(() => start(key: 'sk_live_123'), throwsA(isA<AssertionError>()));
    EsendPulse.instance.track('opened');
    await EsendPulse.instance.flush();
    expect(api.requests, isEmpty);
  });

  test('events are batched, carry the key, an id and a millisecond timestamp', () async {
    final client = start(batch: 3);
    client.track('one', {'n': 1, 'at': DateTime.utc(2026, 1, 2), 'nan': double.nan});
    client.track('two');
    expect(api.requests, isEmpty);
    client.track('three');
    await eventually(() => api.to('/v1/events').isNotEmpty);

    final request = api.to('/v1/events').single;
    expect(request.headers.value('x-api-key'), 'pk_test_abc');
    final events = (request.body as Map)['events'] as List;
    expect(events.map((e) => e['name']), ['one', 'two', 'three']);
    expect(events.first['event_id'], matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    expect(events.first['anonymous_id'], client.anonymousId);
    expect(events.first['timestamp'], matches(RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$')));
    expect(events.first['properties'], {'n': 1, 'at': '2026-01-02T00:00:00.000Z', 'nan': 'NaN'});
  });

  test('a name the server would reject is refused alone, not with its batch', () async {
    final client = start();
    client.track('bad/name');
    client.track('good_name');
    await client.flush();
    final events = (api.to('/v1/events').single.body as Map)['events'] as List;
    expect(events.map((e) => e['name']), ['good_name']);
  });

  test('a server error keeps the events on disk for the next launch', () async {
    api.status = (_) => 503;
    var client = start();
    client.track('kept');
    await client.flush();
    expect(api.to('/v1/events'), hasLength(1));
    await client.dispose();

    api.status = (_) => 202;
    client = start();
    await client.flush();
    final sent = api.to('/v1/events');
    expect(sent, hasLength(2));
    expect(((sent.last.body as Map)['events'] as List).single['name'], 'kept');
  });

  test('a 4xx drops the batch instead of blocking the queue for ever', () async {
    api.status = (_) => 400;
    final client = start();
    client.track('dropped');
    await client.flush();
    api.status = (_) => 202;
    client.track('next');
    await client.flush();
    final last = api.to('/v1/events').last.body as Map;
    expect((last['events'] as List).map((e) => e['name']), ['next']);
  });

  test('the server being unreachable never throws into the app', () async {
    final client = start(host: 'http://127.0.0.1:9');
    client.track('offline');
    await client.flush();
    expect(await client.inbox(), isNull);
    expect(await client.registerPushToken('t'), isFalse);
    expect(await client.remoteConfig({'paywall': 'A'}), {'paywall': 'A'});
    expect(await client.syncInAppMessages(), 0);
    expect(await client.subscriptions(), isNull);
    expect(await client.nativeUnits('home'), isNull);
  });

  test('identify and reset move the push token to whoever is here', () async {
    final client = start();
    await client.registerPushToken('fcm-token-1');
    client.identify('member_42', {'plan': 'pro'}, 'hash-1');
    await client.flush();

    final subs = api.to('/v1/push/subscriptions');
    await eventually(() => api.to('/v1/push/subscriptions').length == 2);
    expect(subs.first.body['kind'], 'fcm');
    expect(subs.first.body['subscription'], {'endpoint': 'fcm-token-1', 'keys': {}});
    expect(api.to('/v1/push/subscriptions')[1].body['external_id'], 'member_42');

    final identify = ((api.to('/v1/events').single.body as Map)['events'] as List).single;
    expect(identify['name'], r'$identify');
    expect(identify['external_id'], 'member_42');
    expect(identify['properties'], {'plan': 'pro'});
    expect(api.to('/v1/events').single.headers.value('x-identity-hash'), 'hash-1');

    final before = client.anonymousId;
    client.reset();
    await eventually(() => api.to('/v1/push/subscriptions').length == 3);
    final after = api.to('/v1/push/subscriptions').last.body as Map;
    expect(after.containsKey('external_id'), isFalse);
    expect(after['anonymous_id'], isNot(before));
    expect(client.externalId, isNull);
  });

  test('the inbox is read with every field the API sends', () async {
    api.reply = (path, _) => path == '/v1/inbox'
        ? {
            'messages': [
              {
                'id': 'a',
                'title': 'Hello',
                'body': 'World',
                'url': 'https://rishidarshan.org/v/abc',
                'image_url': null,
                'layout': 'carousel',
                'slides': [
                  {'title': 'Two', 'body': '', 'image_url': 'https://x/2.png', 'url': null},
                ],
                'cta': {'kind': 'copy', 'label': 'Code', 'value': 'SAVE10'},
                'category': 'offers',
                'created_at': '2026-11-30T10:00:00.000Z',
                'read': false,
              },
            ],
            'unread': 3,
            'unread_by_category': {'offers': 2},
          }
        : {};
    final client = start();
    final page = await client.inbox(limit: 10, category: 'offers', before: DateTime.utc(2026, 12, 1));
    expect(page!.unread, 3);
    expect(page.unreadByCategory, {'offers': 2});
    final card = page.messages.single;
    expect(card.layout, InboxLayout.carousel);
    expect(card.slides.single.imageUrl, 'https://x/2.png');
    expect(card.cta?.kind, InboxCtaKind.copy);
    expect(card.createdAt, DateTime.utc(2026, 11, 30, 10));
    final query = api.to('/v1/inbox').single.query;
    expect(query['category'], 'offers');
    expect(query['limit'], '10');
    expect(query['before'], '2026-12-01T00:00:00.000Z');

    expect(await client.markInboxRead(category: 'offers'), isTrue);
    expect(api.to('/v1/inbox/read').single.body, containsPair('all', true));
    expect(await client.markInboxRead(ids: ['a']), isTrue);
    expect(api.to('/v1/inbox/read').last.body['ids'], ['a']);
    expect(await client.dismissInboxMessage('a'), isTrue);
    expect(await client.clickInboxMessage('a'), isTrue);
  });

  test('an in-app message is shown at its moment, once per session, and reported', () async {
    final presenter = FakePresenter();
    InAppHost.current = presenter;
    api.reply = (path, _) => path == '/v1/inapp'
        ? {
            'messages': [
              {
                'id': 'checkout-offer',
                'layout': 'modal',
                'headline': 'Ten per cent off',
                'cta_label': 'Use it',
                'cta_url': 'rishidarshan://offer',
                'trigger': {'kind': 'screen', 'screenName': 'checkout'},
                'frequency': {'perSession': 1, 'perDay': 2, 'lifetime': 5},
              },
            ],
          }
        : {};
    final client = start();
    String? clicked;
    client.onInAppClick = (message, value) => clicked = '${message.ctaUrl} $value';

    // The moment arrives while the sync is still in flight, and waits for it.
    unawaited(client.syncInAppMessages());
    client.screenViewed('Checkout');
    await eventually(() => presenter.shown.isNotEmpty);
    await eventually(() => api.to('/v1/inapp/shown').isNotEmpty);
    expect(api.to('/v1/inapp/shown').single.body['id'], 'checkout-offer');

    presenter.last!(InAppOutcome.clicked, '9');
    await eventually(() => api.to('/v1/inapp/click').isNotEmpty);
    expect(api.to('/v1/inapp/click').single.body['value'], '9');
    expect(clicked, 'rishidarshan://offer 9');

    client.screenViewed('checkout');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(presenter.shown, hasLength(1));
  });

  test('an app that draws its own messages is asked first', () async {
    final presenter = FakePresenter();
    InAppHost.current = presenter;
    api.reply = (path, _) => path == '/v1/inapp'
        ? {
            'messages': [
              {'id': 'm', 'layout': 'banner_top', 'headline': 'Hi'},
            ],
          }
        : {};
    final client = start();
    final asked = <String>[];
    client.shouldPresentInApp = (message) {
      asked.add(message.id);
      return false;
    };
    await client.syncInAppMessages();
    client.appLaunched();
    await eventually(() => asked.isNotEmpty);
    expect(presenter.shown, isEmpty);
  });

  test('remote config merges over the fallback and is asked for once', () async {
    api.reply = (path, _) => path == '/v1/config'
        ? {
            'config': {'paywall': 'B', 'limit': 3},
          }
        : {};
    final client = start();
    expect(await client.remoteConfig({'paywall': 'A', 'theme': 'dark'}), {'paywall': 'B', 'theme': 'dark', 'limit': 3});
    await client.remoteConfig();
    expect(api.to('/v1/config'), hasLength(1));
    expect(api.to('/v1/config').single.query.keys, ['anonymous_id']);
  });

  test('subscriptions and native display speak the API\'s shapes', () async {
    api.reply = (path, _) => switch (path) {
          '/v1/subscriptions' => {
              'groups': [
                {
                  'id': 'g1',
                  'name': 'Satsang reminders',
                  'description': null,
                  'kind': 'marketing',
                  'subscribed': true,
                  'chosen': false,
                  'manageable': true,
                },
              ],
              'updated': 1,
              'ignored': ['g2'],
            },
          '/v1/native-display' => {
              'slot': 'home_top',
              'units': [
                {
                  'id': 'u1',
                  'layout': 'banner',
                  'priority': 1,
                  'items': [
                    {'title': 'Live now', 'body': '', 'image_url': null, 'cta_label': 'Watch', 'cta_url': '/live'},
                  ],
                  'created_at': '2026-11-30T10:00:00.000Z',
                },
              ],
            },
          _ => {},
        };
    final client = start();
    final groups = await client.subscriptions();
    expect(groups!.single.name, 'Satsang reminders');
    expect(groups.single.chosen, isFalse);
    final update = await client.updateSubscriptions({'g1': false, 'g2': false});
    expect(update!.ignored, ['g2']);
    expect(api.to('/v1/subscriptions').last.body['groups'], [
      {'id': 'g1', 'subscribed': false},
      {'id': 'g2', 'subscribed': false},
    ]);

    final units = await client.nativeUnits('home_top');
    expect(units!.single.layout, NativeLayout.banner);
    expect(units.single.items.single.ctaUrl, '/live');
    expect(await client.nativeShown('u1'), isTrue);
    expect(api.to('/v1/native-display/shown').single.body['id'], 'u1');
  });

  test('places: arriving at one is tracked with its properties', () async {
    api.reply = (path, _) => path == '/v1/geofences'
        ? {
            'geofences': [
              {'id': 'ashram', 'name': 'Ashram', 'latitude': 19.076, 'longitude': 72.8777, 'radius': 200, 'tags': ['satsang']},
            ],
            'refresh_radius': 5000,
          }
        : {};
    final client = start();
    client.geofencing.enable();
    await client.geofencing.onLocation(latitude: 19.0761, longitude: 72.8777, accuracy: 20);
    expect(api.to('/v1/geofences').single.query, {'lat': '19.0761', 'lng': '72.8777'});
    final event = ((api.to('/v1/events').single.body as Map)['events'] as List).single;
    expect(event['name'], r'$geofence_entered');
    expect(event['properties'], {
      'geofence_id': 'ashram',
      'geofence_name': 'Ashram',
      'geofence_tags': ['satsang'],
      'geofence_radius': 200,
    });

    // Close by again: no new fetch, no second arrival.
    await client.geofencing.onLocation(latitude: 19.0762, longitude: 72.8777, accuracy: 20);
    expect(api.to('/v1/geofences'), hasLength(1));
    expect(api.to('/v1/events'), hasLength(1));
  });

  test('a push open is reported against its token and leads to the most specific link', () async {
    start();
    final opens = <PushOpen>[];
    final sub = EsendPulsePush.opens.listen(opens.add);
    const notify = '{"kind":"basic","title":"New video","token":"0123456789abcdef0123456789abcdef",'
        '"url":"https://rishidarshan.org/v/abc","actions":[{"id":"later","label":"Later"}]}';

    final open = await EsendPulsePush.opened({'notify': notify});
    expect(open!.url, 'https://rishidarshan.org/v/abc');
    await eventually(() => api.to('/t/p').isNotEmpty);
    expect(api.to('/t/p').single.body, {'token': '0123456789abcdef0123456789abcdef', 'kind': 'open'});

    // The same tap heard twice (two plugins) counts once.
    expect(await EsendPulsePush.opened({'notify': notify}), isNull);

    final plain = await EsendPulsePush.opened({'url': 'https://rishidarshan.org/v/xyz'});
    expect(plain!.push, isNull);
    expect(plain.url, 'https://rishidarshan.org/v/xyz');
    await Future<void>.delayed(Duration.zero);
    expect(opens.map((o) => o.url), ['https://rishidarshan.org/v/abc', 'https://rishidarshan.org/v/xyz']);
    await sub.cancel();
  });
}
