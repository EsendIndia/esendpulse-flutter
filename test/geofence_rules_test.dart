// The same cases as packages/core/src/geofences.test.ts, GeofenceRulesTest.kt
// and GeofenceRulesTests.swift.
import 'package:esendpulse/esendpulse.dart';
import 'package:flutter_test/flutter_test.dart';

const store = GeofenceSpec(id: 'A', name: 'Store', latitude: 19.076, longitude: 72.8777, radius: 200);

/// Metres north of the store (1 degree of latitude is about 111,195 m).
(double, double) north(double metres) => (store.latitude + metres / 111195.0, store.longitude);

/// "entered | exited | inside", so a whole transition compares in one expect.
String run(Set<String> inside, (double, double) at, {double accuracy = 10}) {
  final r = GeofenceRules.transitions(inside, const [store], latitude: at.$1, longitude: at.$2, accuracy: accuracy);
  return '${r.entered.map((f) => f.id).join(',')}|${r.exited.map((f) => f.id).join(',')}|${(r.inside.toList()..sort()).join(',')}';
}

void main() {
  test('distance Mumbai to Pune', () {
    final d = GeofenceRules.distanceMeters(19.076, 72.8777, 18.5204, 73.8567);
    expect(d > 118000 && d < 122000, isTrue);
  });

  test('distance 400 m north', () {
    final p = north(400);
    expect(GeofenceRules.distanceMeters(store.latitude, store.longitude, p.$1, p.$2).round(), 400);
  });

  test('1: enters at the centre', () => expect(run({}, north(0)), 'A||A'));
  test('2: stays inside in the buffer band', () => expect(run({'A'}, north(230)), '||A'));
  test('3: exits well outside', () => expect(run({'A'}, north(400)), '|A|'));
  test('4: a vague fix widens the buffer',
      () => expect(run({'A'}, north(400), accuracy: 300), '||A'));
  test('5: ignores a fix worse than 1 km',
      () => expect(run({}, north(0), accuracy: 1500), '||'));
  test('6: forgets an unlisted fence without an exit',
      () => expect(run({'GONE'}, north(1000)), '||'));
  test('7: does not enter from the buffer band', () => expect(run({}, north(230)), '||'));

  test('refreshes after moving most of the way', () {
    final far = north(900);
    expect(
      GeofenceRules.shouldRefresh(
        fetchedLatitude: store.latitude,
        fetchedLongitude: store.longitude,
        refreshRadius: 1000,
        latitude: far.$1,
        longitude: far.$2,
      ),
      isTrue,
    );
    final near = north(500);
    expect(
      GeofenceRules.shouldRefresh(
        fetchedLatitude: store.latitude,
        fetchedLongitude: store.longitude,
        refreshRadius: 1000,
        latitude: near.$1,
        longitude: near.$2,
      ),
      isFalse,
    );
  });
}
