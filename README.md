# EsendPulse Flutter SDK

Events, identity, push, the app inbox, in-app messages, native display and
places: the same surface the Android and iOS SDKs have, for a Flutter app.

Pure Dart wherever Dart can do the job, and **no third-party packages**: the
only dependency is Flutter itself. `dart:io` for the network and two JSON
files for what has to survive a launch. A thin native layer does the four
things Dart cannot: read what the device is, draw a rich Android notification,
run the pull job while the app is not running, and show a campaign's custom
HTML in a sandboxed web view.

It runs from Flutter 3.22, Android 5 (minSdk 21) and iOS 12. The Android side
is Java, so it never disagrees with an app's Kotlin version, and it builds with
AGP 7.3 and up.

It does not wrap the native SDKs. They need Android 7 and iOS 15, and a Flutter
app that still serves older phones would lose them. The rules they share (when
an in-app message may appear, how a rich notification is drawn, when somebody
has arrived at a place) are ported here with the same test cases.

## Adding it

```yaml
# pubspec.yaml
dependencies:
  esendpulse:
    git:
      url: https://github.com/EsendIndia/esendpulse-flutter
      ref: v0.1.0
```

That repository is a mirror: the SDK is developed inside the platform monorepo
under `sdks/flutter` and pushed out with `sdks/push-mirrors.sh`, the same way as
the Android and iOS SDKs. Working inside the monorepo, use the path instead:

```yaml
dependencies:
  esendpulse:
    path: ../Notification_Provider_System/sdks/flutter
```

## Starting it

```dart
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  EsendPulse.start(const EsendPulseConfig(
    key: 'pk_live_…',
    host: 'https://api.yourapp.com',
    androidNotificationIcon: 'ic_notification',   // res/drawable/ic_notification.png
  ));
  runApp(const MyApp());
}
```

The key must be a **publishable** (`pk_`) key. A secret key in an app is a
secret key in everybody's hands: the SDK refuses it, stays switched off, and
fails an assertion in a debug build so the mistake is seen before it ships.

`start` returns at once and never waits on the network. Calls made before the
SDK has read its files are queued and run in order.

**Nothing here throws into the app.** A server that cannot be reached means
events that wait on disk, a fetch that answers `null` (so "offline" and
"empty" stay different) and remote config that answers with the fallback.

## Events

```dart
final pulse = EsendPulse.instance;
pulse.track('video_played', {'id': 'abc', 'seconds': 42});
pulse.identify('member_42', {'plan': 'pro'});   // after sign-in
pulse.reset();                                  // after sign-out
```

Events are batched and flushed every few seconds. **The queue is written to
disk**, so an app killed between a tap and a flush still reports the tap on the
next launch. A name the server would reject is refused on its own, here, rather
than costing the batch it would have been sent in.

The first event of each launch carries the device: `$platform`, `$os`,
`$os_version`, `$device`, `$timezone`, `$locale` and `$app_version`.

A project that verifies identities passes the hash its server computed:
`pulse.identify('member_42', {}, hashFromYourServer)`.

## Push

The platform sends app push through FCM. The SDK does not depend on Firebase;
the app that already has `firebase_messaging` hands over the token and the
message data:

```dart
final messaging = FirebaseMessaging.instance;
final token = await messaging.getToken();
if (token != null) EsendPulse.instance.registerPushToken(token);
messaging.onTokenRefresh.listen(EsendPulse.instance.registerPushToken);

FirebaseMessaging.onMessage.listen((m) => EsendPulsePush.handle(m.data));

@pragma('vm:entry-point')
Future<void> onBackgroundMessage(RemoteMessage m) => EsendPulsePush.handle(m.data);
```

`handle` returns false for anything that is not ours, so adding it to an app
that already shows notifications cannot take any of them over. An app that
shows its own foreground notifications keeps doing so for those.

The token follows the person: after `identify` and after `reset` it is
registered again, so a signed-out member's notifications do not keep arriving
on a phone somebody else is now using. `registerApnsToken`,
`registerMiPushToken` and `registerHuaweiToken` are there for apps that send
without Firebase, or alongside it on Chinese handsets.

### Where a tap leads

Every open comes out of one stream, with the most specific link already
chosen (a button's, a carousel slide's, then the notification's):

```dart
EsendPulsePush.opens.listen((open) {
  if (open.url != null) router.go(open.url!);
});
EsendPulsePush.initialOpen();                                          // the tap that launched the app
FirebaseMessaging.onMessageOpenedApp.listen((m) => EsendPulsePush.opened(m.data));
FirebaseMessaging.instance.getInitialMessage().then((m) {
  if (m != null) EsendPulsePush.opened(m.data);
});
```

Taps on notifications the SDK drew arrive by themselves. Taps on ones the
system drew come through `firebase_messaging`, which is why they are passed to
`opened`. Either way the open is reported to the platform once, even when two
plugins both hear it. A push that did not come from eSend Pulse still comes
out of `opens`, with its `url` data key, so every open is routed in one place.

## Rich push notifications

A campaign can send more than a title and a line of text: a carousel, a
countdown, stars to tap, a reply to type, products from your catalog, buttons.

**Android** draws them in the SDK, because the system's own notification is a
fixed layout. `EsendPulsePush.handle` is all it takes; the receiver for the
arrows, stars and reply field is declared by the plugin's manifest, and a tapped
star becomes a `$push_rating` event on the campaign that asked for it. A tap
that opens the app goes to the app's launch activity directly, because Android
12 no longer lets a notification's receiver start one.

The small icon comes from `androidNotificationIcon`, else from the
`com.google.firebase.messaging.default_notification_icon` meta-data the app
already gives Firebase. A notification channel the payload names but the app
never created falls back to the SDK's own, instead of being dropped by Android.

**iOS** never lets an app draw a notification. The work happens in a
notification service extension, which iOS runs for a few seconds before
showing one. Add one to the app (File, New, Target, Notification Service
Extension), then in `ios/Podfile`:

```ruby
target 'NotificationService' do
  use_frameworks!
  pod 'EsendPulseNotificationService', :path => '.symlinks/plugins/esendpulse/ios/NotificationService'
end
```

and make the extension this, with the API host in the extension's Info.plist
under `EsendPulseHost`:

```swift
import EsendPulseNotificationService

class NotificationService: EsendPulseNotificationServiceExtension {}
```

An extension that already does something (OneSignal's, for one) calls
`EsendPulseNotificationService.enrich(request, apiHost:completion:)` from its
own `didReceive` instead. It attaches the picture, registers the buttons, the
stars and the reply field, swaps in a countdown's closing words, and reports
that the notification arrived. The pod has no Flutter in it.

For the buttons to reach the app, `AppDelegate` makes Flutter the
notification center's delegate, the same line `flutter_local_notifications`
asks for:

```swift
UNUserNotificationCenter.current().delegate = self
```

**What arrives without the SDK.** A standard or big-picture notification is
drawn by the system and reaches every handset. On Android everything else is a
data-only message so this code can draw it, which means it is not shown on a
device with the app force-stopped. The dashboard says so next to each template.

### Pull notifications (Android)

Some Android builds (Xiaomi, Oppo, Vivo, Huawei) stop a backgrounded app so
thoroughly that FCM never wakes it. With `pullNotifications: true` the SDK
fetches the pushes this handset missed on every return to the foreground and
on a system job every `pullIntervalMinutes` (fifteen at the least), draws the
ones it has not drawn, and tells the server, which counts them as "Delivered by
pull" on the push page. Nothing is ever drawn twice.

## App inbox

```dart
final page = await EsendPulse.instance.inbox(limit: 20, category: 'offers');
if (page != null) print('${page.unread} unread, ${page.messages.length} cards');

EsendPulse.instance.markInboxRead();                 // whole tray, a category, or ids
EsendPulse.instance.clickInboxMessage(message.id);
EsendPulse.instance.dismissInboxMessage(message.id); // clears it from the tray
EsendPulse.instance.inboxCategories();               // the tabs the dashboard defines
EsendPulse.instance.watchInboxUnread().listen(updateBadge);
```

Paging is by the oldest card you already have (`before: oldest.createdAt`),
not by an offset: the tray grows at the top while somebody is reading it. The
unread counts are always whole-tray, per category included, so a tab nobody is
looking at keeps its badge.

Or drop in the tray as it is (tabs, cards, carousels, a copy-code button, swipe
to clear, pull to refresh, paging), styled from the app's theme:

```dart
EsendPulseInbox(onOpen: (message, url) => router.go(url))
```

## In-app messages

Put the overlay round the app once:

```dart
MaterialApp(
  builder: (context, child) => EsendPulseOverlay(child: child!),
  navigatorObservers: [EsendPulseScreenObserver()],   // optional: named routes as screens
)
```

Then sync at launch and tell the SDK what is happening. The server decides
*what* somebody is eligible for; the device decides *when*.

```dart
final pulse = EsendPulse.instance;
pulse.syncInAppMessages();
pulse.appLaunched();
pulse.screenViewed('checkout');
pulse.trackAndTrigger('added_to_cart');          // tracks AND offers the moment
pulse.onInAppClick = (message, value) => router.go(message.ctaUrl!);
```

A moment that arrives while the sync is in flight waits for it, so
`appLaunched()` straight after `syncInAppMessages()` works.

A dialog, a half sheet, a full cover and a custom page open as routes on the
root navigator, so the back button closes them; a banner and the corner video
float over the app without taking its touches. The card takes its colours from
the app's theme, dark mode included. Custom HTML runs in a sandboxed web view
(no storage, no file access, an opaque origin) and talks back as it does on
the web:

```javascript
parent.postMessage({ notify: 'click', value: '9' }, '*')   // or { notify: 'dismiss' }
```

A `value` (up to 64 characters) is kept on the message and recorded as an
`inapp_response` event, which is all the dashboard's NPS, star-rating, form and
game messages need.

To draw them yourself, return false and report what happened:

```dart
pulse.shouldPresentInApp = (message) { show(message); return false; };
pulse.inAppShown(message.id);
pulse.inAppClicked(message.id, answer);
pulse.inAppDismissed(message.id);
```

### Frequency

Each message carries its own caps (per session, per day, ever) and the SDK
enforces them on the device. A session ends after 30 minutes in the background
(`sessionTimeout`). Pressing a message's button retires it for good; closing it
by hand stops it for the rest of that session.

## Native display

A slot in the app's own layout, filled from the dashboard:

```dart
EsendPulseNativeDisplay(slot: 'home_top', onOpen: (item, url) => router.go(url))
```

An empty slot draws nothing, and the impression is recorded once the unit has
actually been laid out. `nativeUnits(slot)` and `nativeShown/Clicked/Dismissed`
are there to draw it yourself.

## Remote config and preferences

```dart
final config = await pulse.remoteConfig({'paywall': 'A'});   // the fallback is the contract
final groups = await pulse.subscriptions();                  // the preference centre's groups
await pulse.updateSubscriptions({groupId: false});           // only the groups named change
```

## Places (geofencing)

Places are set up on the dashboard (**Audience, Places**). Arriving at or
leaving one tracks `$geofence_entered` / `$geofence_exited` with `geofence_id`,
`geofence_name`, `geofence_tags` and `geofence_radius`.

The SDK depends on no location plugin, so an app that does not use places
carries no location code and asks for no location permission. One that does
passes in whatever its own plugin reports:

```dart
pulse.geofencing.enable();
Geolocator.getPositionStream().listen((p) => pulse.geofencing.onLocation(
      latitude: p.latitude, longitude: p.longitude, accuracy: p.accuracy));
```

It asks the API for the places nearest the phone, decides arrivals with the
same hysteresis as the native SDKs, and asks again once the phone has moved
most of the way out of that area. Everything is kept on disk, so the same calls
work from a background location isolate that started the SDK.

## Tests

```bash
flutter test
```

The rules tests are deliberately the same cases as
`packages/core/src/inapp-message.test.ts`, `push-template.test.ts`,
`geofences.test.ts` and their Kotlin and Swift counterparts: the failure worth
guarding against is the copies drifting apart. `client_test.dart` runs the
client against a local HTTP server: batching, retries, the disk queue across a
restart, identity, the inbox, in-app moments, config, places and push opens.

`live_api_test.dart` makes every request against a real `apps/api` and is
skipped unless pointed at one:

```bash
ESENDPULSE_HOST=http://localhost:4000 ESENDPULSE_KEY_FILE=/path/to/pk.txt \
  flutter test test/live_api_test.dart
```

The Java copy of the drawing rules has JUnit tests of its own:

```bash
cd example/android && ./gradlew :esendpulse:testDebugUnitTest
```

## Running the example

`example/` checks the SDK against a stack. Its Android build uses the same
toolchain as the oldest app that depends on this SDK (AGP 7.3, Gradle 7.5,
Kotlin 1.9.22, minSdk 21), so a green build there is the compatibility check.
Key, host and user come from a defines file, so the key is never on a command
line:

```bash
cd example
flutter run --dart-define-from-file=local.json
# local.json: {"ESENDPULSE_KEY": "pk_test_…", "ESENDPULSE_HOST": "http://10.0.2.2:4000", "ESENDPULSE_USER": "flutter-demo"}
```

`10.0.2.2` is the Android emulator's name for the host machine's `localhost`.
