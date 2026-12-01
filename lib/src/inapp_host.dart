import 'models.dart';

/// What happened to a message on screen.
enum InAppOutcome { shown, clicked, dismissed }

/// Whatever is able to draw an in-app message right now: the
/// `EsendPulseOverlay` widget, once it is in the tree.
///
/// A registry rather than a reference the client holds, because the overlay
/// is built by `MaterialApp.builder` after `EsendPulse.start` has run, and can
/// be rebuilt, moved or removed by the app at any time.
abstract interface class InAppPresenter {
  /// Draw [message], reporting what happens to it through [onOutcome].
  /// False when it cannot be drawn now (another one is on screen).
  bool present(InAppMessage message, void Function(InAppOutcome outcome, String? value) onOutcome);
}

abstract final class InAppHost {
  static InAppPresenter? current;
}
