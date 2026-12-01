import 'dart:async';

import 'package:esendpulse/esendpulse.dart';
import 'package:flutter/material.dart';

/// A small app for checking the SDK against a stack. The key, host and user
/// come from --dart-define, so one build can be pointed anywhere:
///
///   flutter run --dart-define=ESENDPULSE_KEY=pk_test_… \
///     --dart-define=ESENDPULSE_HOST=http://10.0.2.2:4000 \
///     --dart-define=ESENDPULSE_USER=flutter-demo
const _key = String.fromEnvironment('ESENDPULSE_KEY');
const _host = String.fromEnvironment('ESENDPULSE_HOST', defaultValue: 'http://10.0.2.2:4000');
const _user = String.fromEnvironment('ESENDPULSE_USER');

final _navigator = GlobalKey<NavigatorState>();

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (_key.isNotEmpty) {
    final client = EsendPulse.start(const EsendPulseConfig(key: _key, host: _host, pullNotifications: true));
    if (_user.isNotEmpty) client.identify(_user, {'source': 'flutter-example'});
    client.onInAppClick = (message, value) => _show('In-app button: ${message.ctaUrl} ${value ?? ''}'.trim());
    unawaited(client.syncInAppMessages());
    client.appLaunched();
  }
  EsendPulsePush.opens.listen((open) => _show('Opened: ${open.url ?? 'no link'}'));
  unawaited(EsendPulsePush.initialOpen());
  runApp(const ExampleApp());
}

void _show(String text) {
  final context = _navigator.currentContext;
  if (context != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'eSend Pulse example',
      navigatorKey: _navigator,
      navigatorObservers: [EsendPulseScreenObserver()],
      theme: ThemeData(colorSchemeSeed: const Color(0xFF8C5EA6), useMaterial3: true),
      builder: (context, child) => EsendPulseOverlay(navigatorKey: _navigator, child: child!),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _status = _key.isEmpty ? 'Run with --dart-define=ESENDPULSE_KEY=pk_… to connect.' : 'Connected to $_host';

  EsendPulse? get _client => EsendPulse.maybeInstance;

  void _say(String status) => setState(() => _status = status);

  Future<void> _drawSamplePush() async {
    const sample = '{"v":1,"kind":"rating","title":"How was today\'s satsang?","body":"Tap a star",'
        '"token":"00000000000000000000000000000000","stars":5,"thanksTitle":"Thank you",'
        '"url":"https://example.com/v/sample"}';
    final drawn = await EsendPulsePush.handle({'notify': sample});
    _say(drawn ? 'Sample rich notification drawn' : 'Rich notifications are drawn on Android only');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('eSend Pulse')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(_status),
          const SizedBox(height: 8),
          const EsendPulseNativeDisplay(slot: 'home'),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () {
              _client?.trackAndTrigger('example_tapped', {'at': DateTime.now()});
              _client?.flush();
              _say('Tracked example_tapped');
            },
            child: const Text('Track an event'),
          ),
          OutlinedButton(
            onPressed: () async {
              final count = await _client?.syncInAppMessages() ?? 0;
              _client?.appLaunched();
              _say('$count in-app messages waiting');
            },
            child: const Text('Sync in-app messages'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              settings: const RouteSettings(name: 'inbox'),
              builder: (_) => Scaffold(
                appBar: AppBar(title: const Text('Inbox')),
                body: EsendPulseInbox(onOpen: (message, url) => _show('Inbox link: $url')),
              ),
            )),
            child: const Text('Open the inbox'),
          ),
          OutlinedButton(
            onPressed: () async {
              final config = await _client?.remoteConfig({'welcome': 'Hello'});
              _say('Config: $config');
            },
            child: const Text('Read remote config'),
          ),
          OutlinedButton(
            onPressed: () async {
              final groups = await _client?.subscriptions();
              _say(groups == null ? 'Preferences unavailable' : '${groups.length} subscription groups');
            },
            child: const Text('Read preferences'),
          ),
          OutlinedButton(onPressed: _drawSamplePush, child: const Text('Draw a sample rich notification')),
          OutlinedButton(
            onPressed: () async {
              final drawn = await _client?.pullPendingPushes() ?? 0;
              _say('$drawn missed pushes drawn');
            },
            child: const Text('Pull missed pushes'),
          ),
          OutlinedButton(
            onPressed: () async {
              _client?.geofencing.enable();
              await _client?.geofencing.onLocation(latitude: 19.076, longitude: 72.8777, accuracy: 20);
              _say('Location passed to places');
            },
            child: const Text('Pass a location to places'),
          ),
        ],
      ),
    );
  }
}
