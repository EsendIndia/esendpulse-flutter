import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../inapp_host.dart';
import '../inapp_rules.dart';
import '../models.dart';
import 'html_view.dart';

/// Where the SDK draws in-app messages.
///
/// Put it around the app once, in `MaterialApp.builder`:
///
/// ```dart
/// MaterialApp(builder: (context, child) => EsendPulseOverlay(child: child!))
/// ```
///
/// A dialog, a half sheet, a full cover and a custom page open as routes on
/// the app's root navigator, so the back button closes them the way it closes
/// everything else. A banner and the corner video float above the app without
/// taking its touches, which is the point of them. The card takes its colours
/// from the app's theme, so it belongs to the app it appears in, dark mode
/// included.
///
/// An app with its own design system sets `shouldPresentInApp` on the client,
/// returns false and draws the message itself.
class EsendPulseOverlay extends StatefulWidget {
  const EsendPulseOverlay({super.key, required this.child, this.navigatorKey, this.accentColor});

  final Widget child;

  /// The root navigator. Found by itself when not given.
  final GlobalKey<NavigatorState>? navigatorKey;

  /// The button colour. The theme's primary colour when not given.
  final Color? accentColor;

  @override
  State<EsendPulseOverlay> createState() => _EsendPulseOverlayState();
}

typedef _Outcome = void Function(InAppOutcome outcome, String? value);

class _EsendPulseOverlayState extends State<EsendPulseOverlay> implements InAppPresenter {
  InAppMessage? _floating;
  _Outcome? _floatingOutcome;
  bool _routeOpen = false;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    InAppHost.current = this;
  }

  @override
  void dispose() {
    if (identical(InAppHost.current, this)) InAppHost.current = null;
    super.dispose();
  }

  @override
  bool present(InAppMessage message, _Outcome onOutcome) {
    if (!mounted || _routeOpen || _floating != null) return false;
    if (message.layout.isFloating || message.layout.isBanner) {
      setState(() {
        _floating = message;
        _floatingOutcome = onOutcome;
        _visible = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _floating == message) setState(() => _visible = true);
      });
      onOutcome(InAppOutcome.shown, null);
      return true;
    }

    final navigator = widget.navigatorKey?.currentState ?? _findNavigator();
    if (navigator == null) return false;
    _routeOpen = true;
    onOutcome(InAppOutcome.shown, null);
    navigator
        .push<_Ending>(_MessageRoute(message: message, accent: widget.accentColor))
        .then((ending) {
      _routeOpen = false;
      // A route popped by the back button or the backdrop is a dismissal.
      final end = ending ?? const _Ending(InAppOutcome.dismissed);
      onOutcome(end.outcome, end.value);
    });
    return true;
  }

  /// The first navigator below this widget: the app's root one.
  NavigatorState? _findNavigator() {
    NavigatorState? found;
    void visit(Element element) {
      if (found != null) return;
      if (element is StatefulElement && element.state is NavigatorState) {
        found = element.state as NavigatorState;
        return;
      }
      element.visitChildren(visit);
    }

    context.visitChildElements(visit);
    return found;
  }

  void _endFloating(InAppOutcome outcome, [String? value]) {
    final callback = _floatingOutcome;
    if (callback == null) return;
    _floatingOutcome = null;
    callback(outcome, value);
    setState(() => _visible = false);
  }

  @override
  Widget build(BuildContext context) {
    final message = _floating;
    return Stack(
      children: [
        widget.child,
        if (message != null)
          Positioned.fill(
            child: AnimatedOpacity(
              opacity: _visible ? 1 : 0,
              duration: const Duration(milliseconds: 150),
              onEnd: () {
                if (!_visible && _floatingOutcome == null) setState(() => _floating = null);
              },
              child: Material(
                type: MaterialType.transparency,
                child: message.layout.isFloating
                    ? _Pip(message: message, accent: widget.accentColor, onEnd: _endFloating)
                    : _Banner(message: message, accent: widget.accentColor, onEnd: _endFloating),
              ),
            ),
          ),
      ],
    );
  }
}

class _Ending {
  const _Ending(this.outcome, [this.value]);
  final InAppOutcome outcome;
  final String? value;
}

/// A dialog, half sheet, cover or custom page, as a route.
class _MessageRoute extends PopupRoute<_Ending> {
  _MessageRoute({required this.message, this.accent});

  final InAppMessage message;
  final Color? accent;

  @override
  Color? get barrierColor => const Color(0x73000000);

  @override
  bool get barrierDismissible => message.dismissible;

  @override
  String? get barrierLabel => 'Close';

  @override
  Duration get transitionDuration => const Duration(milliseconds: 150);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    void end(InAppOutcome outcome, [String? value]) {
      if (isActive && isCurrent) Navigator.of(context).pop(_Ending(outcome, value));
    }

    return PopScope(
      canPop: message.dismissible,
      child: Material(type: MaterialType.transparency, child: _Page(message: message, accent: accent, onEnd: end)),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      FadeTransition(opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut), child: child);
}

typedef _End = void Function(InAppOutcome outcome, [String? value]);

class _Page extends StatelessWidget {
  const _Page({required this.message, required this.accent, required this.onEnd});

  final InAppMessage message;
  final Color? accent;
  final _End onEnd;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final surface = Theme.of(context).colorScheme.surface;
    final html = message.html;

    switch (message.layout) {
      case InAppLayout.customHtml when html != null && EsendPulseHtmlView.isSupported:
        return ColoredBox(
          color: surface,
          child: Padding(
            padding: EdgeInsets.only(top: media.padding.top, bottom: media.padding.bottom),
            child: Stack(
              children: [
                Positioned.fill(
                  child: EsendPulseHtmlView(
                    html: html,
                    onMessage: (kind, value) {
                      if (kind == 'click') onEnd(InAppOutcome.clicked, value);
                      if (kind == 'dismiss') onEnd(InAppOutcome.dismissed);
                    },
                  ),
                ),
                if (message.dismissible)
                  Positioned(top: 8, right: 8, child: _CloseButton(onTap: () => onEnd(InAppOutcome.dismissed))),
              ],
            ),
          ),
        );

      case InAppLayout.cover || InAppLayout.customHtml:
        return ColoredBox(
          color: surface,
          child: SafeArea(
            child: Stack(
              children: [
                SingleChildScrollView(child: _Content(message: message, accent: accent, onEnd: onEnd)),
                if (message.dismissible)
                  Positioned(top: 8, right: 8, child: _CloseButton(onTap: () => onEnd(InAppOutcome.dismissed))),
              ],
            ),
          ),
        );

      case InAppLayout.halfInterstitial:
        // A fixed 60%: a sheet whose height followed its content would be a
        // different size for every message in a campaign.
        return Align(
          alignment: Alignment.bottomCenter,
          child: _Card(
            message: message,
            onEnd: onEnd,
            radius: const BorderRadius.vertical(top: Radius.circular(14)),
            child: SizedBox(
              height: media.size.height * 0.6,
              width: double.infinity,
              child: SingleChildScrollView(
                padding: EdgeInsets.only(bottom: media.padding.bottom),
                child: _Content(message: message, accent: accent, onEnd: onEnd),
              ),
            ),
          ),
        );

      default:
        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: math.min(420, media.size.width - 40),
              maxHeight: media.size.height * 0.85,
            ),
            child: _Card(
              message: message,
              onEnd: onEnd,
              radius: BorderRadius.circular(14),
              child: SingleChildScrollView(child: _Content(message: message, accent: accent, onEnd: onEnd)),
            ),
          ),
        );
    }
  }
}

/// The surface a fixed layout sits on, with its close button.
class _Card extends StatelessWidget {
  const _Card({required this.message, required this.onEnd, required this.radius, required this.child});

  final InAppMessage message;
  final _End onEnd;
  final BorderRadius radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: radius,
      child: ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: Stack(
          children: [
            child,
            if (message.dismissible)
              Positioned(top: 8, right: 8, child: _CloseButton(onTap: () => onEnd(InAppOutcome.dismissed))),
          ],
        ),
      ),
    );
  }
}

/// Picture, headline, body and button: every fixed layout's content.
class _Content extends StatelessWidget {
  const _Content({required this.message, required this.accent, required this.onEnd, this.compact = false});

  final InAppMessage message;
  final Color? accent;
  final _End onEnd;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final image = message.imageUrl;
    final hasCta = (message.ctaLabel ?? '').isNotEmpty && (message.ctaUrl ?? '').isNotEmpty;
    return Padding(
      padding: EdgeInsets.all(compact ? 12 : 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (image != null && !compact) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.network(
                image,
                height: 160,
                width: double.infinity,
                fit: BoxFit.cover,
                // A picture that does not load must not hold up the words.
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
            const SizedBox(height: 8),
          ],
          Padding(
            // Room for the close button over the top-right corner.
            padding: EdgeInsets.only(right: message.dismissible ? 32 : 0),
            child: Text(
              message.headline,
              style: TextStyle(
                fontSize: compact ? 15 : 20,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
          if (message.body.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(message.body, style: TextStyle(fontSize: compact ? 13 : 15, color: scheme.onSurfaceVariant)),
          ],
          if (hasCta) ...[
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => onEnd(InAppOutcome.clicked),
              style: FilledButton.styleFrom(
                backgroundColor: accent ?? scheme.primary,
                foregroundColor: accent == null ? scheme.onPrimary : Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              child: Text(message.ctaLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

/// A strip at the top or the bottom. It does not dim the app or take its
/// touches: it is information, not a demand for attention.
class _Banner extends StatelessWidget {
  const _Banner({required this.message, required this.accent, required this.onEnd});

  final InAppMessage message;
  final Color? accent;
  final _End onEnd;

  @override
  Widget build(BuildContext context) {
    final top = message.layout == InAppLayout.bannerTop;
    return SafeArea(
      child: Align(
        alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            color: Theme.of(context).colorScheme.surface,
            child: Stack(
              children: [
                _Content(message: message, accent: accent, onEnd: onEnd, compact: true),
                if (message.dismissible)
                  Positioned(top: 8, right: 8, child: _CloseButton(onTap: () => onEnd(InAppOutcome.dismissed))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A muted, looping video in a corner. Everything outside the card falls
/// through to the app; tapping the card is the click.
class _Pip extends StatelessWidget {
  const _Pip({required this.message, required this.accent, required this.onEnd});

  final InAppMessage message;
  final Color? accent;
  final _End onEnd;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final width = math.min(240.0, media.size.width - 32);
    final corner = message.corner ?? 'bottom_right';
    final video = message.videoUrl;
    final hasCta = (message.ctaUrl ?? '').isNotEmpty;

    final card = GestureDetector(
      onTap: hasCta ? () => onEnd(InAppOutcome.clicked) : null,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: ColoredBox(
          color: Colors.black,
          child: SizedBox(
            width: width,
            child: Stack(
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      height: width * 9 / 16,
                      width: width,
                      child: video != null && EsendPulseHtmlView.isSupported
                          ? EsendPulseHtmlView.video(
                              url: video,
                              // A video that cannot play must not leave a black box for ever.
                              onMessage: (kind, _) {
                                if (kind == 'error') onEnd(InAppOutcome.dismissed);
                              },
                            )
                          : null,
                    ),
                    if (message.headline.isNotEmpty || message.body.isNotEmpty || hasCta)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (message.headline.isNotEmpty)
                              Text(
                                message.headline,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13, color: Colors.white, fontWeight: FontWeight.w600),
                              ),
                            if (message.body.isNotEmpty)
                              Text(
                                message.body,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12, color: Color(0xFFCFC7DC)),
                              ),
                            if (hasCta && (message.ctaLabel ?? '').isNotEmpty)
                              Container(
                                margin: const EdgeInsets.only(top: 6),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: accent ?? Theme.of(context).colorScheme.primary,
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Text(
                                  message.ctaLabel!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12, color: Colors.white),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
                if (message.dismissible)
                  Positioned(top: 6, right: 6, child: _CloseButton(onTap: () => onEnd(InAppOutcome.dismissed))),
              ],
            ),
          ),
        ),
      ),
    );

    return SafeArea(
      child: Align(
        alignment: Alignment(corner.endsWith('left') ? -1 : 1, corner.startsWith('top') ? -1 : 1),
        child: Padding(padding: const EdgeInsets.all(16), child: card),
      ),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: 'Close',
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(color: scheme.surface, shape: BoxShape.circle),
          child: Icon(Icons.close, size: 16, color: scheme.onSurfaceVariant),
        ),
      ),
    );
  }
}
