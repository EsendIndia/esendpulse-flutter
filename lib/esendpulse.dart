/// eSend Pulse for Flutter.
///
/// ```dart
/// EsendPulse.start(const EsendPulseConfig(key: 'pk_live_…', host: 'https://api.esendpulse.com'));
/// ```
library;

export 'src/client.dart' show EsendPulse, EsendPulseConfig, EsendPulseGeofencing;
export 'src/geofence_rules.dart';
export 'src/inapp_rules.dart';
export 'src/models.dart';
export 'src/push.dart';
export 'src/push_rules.dart';
export 'src/transport.dart' show TransportException, TransportErrorKind;
export 'src/widgets/html_view.dart' show EsendPulseHtmlView;
export 'src/widgets/inapp_overlay.dart';
export 'src/widgets/inbox_view.dart';
export 'src/widgets/native_display.dart';
export 'src/widgets/screen_observer.dart';
