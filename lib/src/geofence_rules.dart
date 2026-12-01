import 'dart:math' as math;

/// The geofence rules: a port of `packages/core/src/geofences.ts`, with the
/// same haversine, the same hysteresis and the same seven cases as the
/// TypeScript, Kotlin and Swift copies.

class GeofenceSpec {
  const GeofenceSpec({
    required this.id,
    required this.name,
    required this.latitude,
    required this.longitude,
    required this.radius,
    this.tags = const [],
  });

  final String id;
  final String name;
  final double latitude;
  final double longitude;

  /// Metres.
  final double radius;
  final List<String> tags;

  Map<String, Object> toJson() => {
        'id': id,
        'name': name,
        'latitude': latitude,
        'longitude': longitude,
        'radius': radius,
        'tags': tags,
      };

  static GeofenceSpec? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final lat = raw['latitude'];
    final lng = raw['longitude'];
    if (id is! String || lat is! num || lng is! num) return null;
    final radius = raw['radius'];
    final tags = raw['tags'];
    return GeofenceSpec(
      id: id,
      name: raw['name'] is String ? raw['name'] as String : '',
      latitude: lat.toDouble(),
      longitude: lng.toDouble(),
      radius: radius is num ? radius.toDouble() : 200,
      tags: tags is List ? tags.whereType<String>().toList() : const [],
    );
  }
}

class GeofenceTransition {
  const GeofenceTransition({required this.entered, required this.exited, required this.inside});
  final List<GeofenceSpec> entered;
  final List<GeofenceSpec> exited;
  final Set<String> inside;
}

abstract final class GeofenceRules {
  /// No decision on a fix worse than this (a cell-tower guess).
  static const maxAccuracy = 1000.0;

  /// Leaving needs at least this much beyond the radius, so GPS jitter at the
  /// edge does not read as somebody walking in and out.
  static const exitBuffer = 50.0;

  static double distanceMeters(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    double rad(double deg) => deg * math.pi / 180;
    final dLat = rad(lat2 - lat1);
    final dLng = rad(lng2 - lng1);
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.sin(dLng / 2) * math.sin(dLng / 2);
    return 2 * r * math.asin(math.min(1.0, math.sqrt(h)));
  }

  /// Who arrived and who left at a new fix. Inside means distance <= radius;
  /// outside means distance > radius + max(accuracy, 50 m). A fence no longer
  /// in the list is forgotten quietly, not exited.
  static GeofenceTransition transitions(
    Set<String> inside,
    List<GeofenceSpec> fences, {
    required double latitude,
    required double longitude,
    required double accuracy,
  }) {
    final known = {for (final f in fences) f.id};
    final next = inside.where(known.contains).toSet();
    if (accuracy.isNaN || accuracy < 0 || accuracy > maxAccuracy) {
      return GeofenceTransition(entered: const [], exited: const [], inside: next);
    }
    final entered = <GeofenceSpec>[];
    final exited = <GeofenceSpec>[];
    final buffer = math.max(accuracy, exitBuffer);
    for (final f in fences) {
      final d = distanceMeters(latitude, longitude, f.latitude, f.longitude);
      if (!next.contains(f.id) && d <= f.radius) {
        next.add(f.id);
        entered.add(f);
      } else if (next.contains(f.id) && d > f.radius + buffer) {
        next.remove(f.id);
        exited.add(f);
      }
    }
    return GeofenceTransition(entered: entered, exited: exited, inside: next);
  }

  /// Ask for the nearest places again once somebody has moved most (80%) of
  /// the way out of the area the last answer covered.
  static bool shouldRefresh({
    required double fetchedLatitude,
    required double fetchedLongitude,
    required double refreshRadius,
    required double latitude,
    required double longitude,
  }) =>
      distanceMeters(fetchedLatitude, fetchedLongitude, latitude, longitude) > refreshRadius * 0.8;

  /// The event's properties: the names the dashboard and journey filters read.
  static Map<String, Object> eventProperties(GeofenceSpec f) => {
        'geofence_id': f.id,
        'geofence_name': f.name,
        'geofence_tags': f.tags,
        'geofence_radius': f.radius.toInt(),
      };
}
