part of 'client.dart';

/// Places: `$geofence_entered` and `$geofence_exited` events when the phone
/// arrives at or leaves one of the places set up on the dashboard
/// (Audience, Places), with `geofence_id`, `geofence_name`, `geofence_tags`
/// and `geofence_radius`.
///
/// The app supplies the locations. The SDK depends on no location plugin, so
/// an app that does not use places carries no location code and no location
/// permission, and one that does keeps whichever plugin it already has:
///
/// ```dart
/// EsendPulse.instance.geofencing.enable();
/// Geolocator.getPositionStream().listen((p) => EsendPulse.instance.geofencing
///     .onLocation(latitude: p.latitude, longitude: p.longitude, accuracy: p.accuracy));
/// ```
///
/// The SDK asks the API for the places nearest the phone, decides arrivals and
/// departures with the same rules as the native SDKs (`GeofenceRules`), and
/// asks again once the phone has moved most of the way out of that area.
/// Everything it remembers is on disk, so the same calls work from a
/// background isolate that started the SDK.
class EsendPulseGeofencing {
  EsendPulseGeofencing._(this._client);

  final EsendPulse _client;
  Future<void> _work = Future.value();

  bool get isEnabled => _client._isReady && _client._store.geofencing['enabled'] == true;

  /// Turn places on. Stays on across launches. The next location fetches the
  /// nearest places and counts somebody already inside one as arriving.
  void enable() => unawaited(_client._run(() => _client._store.geofencing = {'enabled': true}, null));

  /// Turn places off and forget where the phone was.
  void disable() => unawaited(_client._run(() => _client._store.geofencing = {}, null));

  /// A new fix. [accuracy] is in metres; a fix worse than a kilometre is
  /// ignored rather than guessed from.
  Future<void> onLocation({required double latitude, required double longitude, double accuracy = 100}) =>
      _client._run(() => _work = _work.then((_) => _evaluate(latitude, longitude, accuracy)), null);

  Future<void> _evaluate(double latitude, double longitude, double accuracy) async {
    final store = _client._store;
    var state = store.geofencing;
    if (state['enabled'] != true) return;

    var fences = _parse(state['fences']);
    final fetched = state['fetched'];
    final stale = fences == null ||
        fetched is! Map ||
        fetched['lat'] is! num ||
        fetched['lng'] is! num ||
        fetched['refresh'] is! num ||
        GeofenceRules.shouldRefresh(
          fetchedLatitude: (fetched['lat'] as num).toDouble(),
          fetchedLongitude: (fetched['lng'] as num).toDouble(),
          refreshRadius: (fetched['refresh'] as num).toDouble(),
          latitude: latitude,
          longitude: longitude,
        );

    if (stale) {
      try {
        final json = await _client._transport.getJson('/v1/geofences', {'lat': '$latitude', 'lng': '$longitude'});
        fences = _parse(json['geofences']) ?? const [];
        final refresh = json['refresh_radius'];
        state = {
          ...store.geofencing,
          'fences': [for (final f in fences) f.toJson()],
          'fetched': {'lat': latitude, 'lng': longitude, 'refresh': refresh is num ? refresh : 5000},
        };
        store.geofencing = state;
      } on TransportException catch (error) {
        debugPrint('[esendpulse] could not fetch places: $error');
      }
    }
    if (store.geofencing['enabled'] != true) return;

    final inside = {
      if (state['inside'] is List) ...(state['inside'] as List).whereType<String>(),
    };
    final result = GeofenceRules.transitions(
      inside,
      fences ?? const [],
      latitude: latitude,
      longitude: longitude,
      accuracy: accuracy,
    );
    store.geofencing = {...store.geofencing, 'inside': result.inside.toList()};
    for (final f in result.entered) {
      _client.track(r'$geofence_entered', GeofenceRules.eventProperties(f));
    }
    for (final f in result.exited) {
      _client.track(r'$geofence_exited', GeofenceRules.eventProperties(f));
    }
    if (result.entered.isNotEmpty || result.exited.isNotEmpty) await _client.flush();
  }

  static List<GeofenceSpec>? _parse(Object? raw) {
    if (raw is! List) return null;
    return [
      for (final item in raw)
        if (GeofenceSpec.fromJson(item) case final spec?) spec,
    ];
  }
}
