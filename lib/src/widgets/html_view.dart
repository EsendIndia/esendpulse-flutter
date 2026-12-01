import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// A sandboxed native web view: a campaign's custom HTML, or the corner video.
///
/// Native because Dart cannot run a page, and the SDK's own rather than
/// `webview_flutter` because this one is locked down the same way the native
/// SDKs lock theirs (no storage, no file access, an opaque origin, nothing
/// of the app on offer) and costs the host app no extra packages.
///
/// The page talks back the way it does on the web:
/// `parent.postMessage({ notify: 'click', value: '9' }, '*')`, or `'dismiss'`.
class EsendPulseHtmlView extends StatefulWidget {
  const EsendPulseHtmlView({
    super.key,
    required this.html,
    this.autoplay = false,
    this.interactive = true,
    this.onMessage,
  });

  /// A muted, looping, inline video that fills the view, for the corner layout.
  EsendPulseHtmlView.video({super.key, required String url, this.onMessage})
      : html = _videoPage(url),
        autoplay = true,
        interactive = false;

  final String html;

  /// Let media start without a tap. Only for the muted corner video.
  final bool autoplay;

  /// False to let taps fall through to the widget around it.
  final bool interactive;

  /// `click` (with what the page answered), `dismiss`, or `error`.
  final void Function(String kind, String? value)? onMessage;

  /// Whether this platform has the native view at all.
  static bool get isSupported =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  static String _videoPage(String url) {
    final src = const HtmlEscape(HtmlEscapeMode.attribute).convert(url);
    return '<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">'
        '<style>html,body{margin:0;height:100%;background:#000;overflow:hidden}'
        'video{width:100%;height:100%;object-fit:cover}</style></head><body>'
        '<video src="$src" autoplay muted loop playsinline></video>'
        '<script>document.querySelector("video").addEventListener("error",function(){'
        'parent.postMessage({notify:"error"},"*")});</script></body></html>';
  }

  @override
  State<EsendPulseHtmlView> createState() => _EsendPulseHtmlViewState();
}

class _EsendPulseHtmlViewState extends State<EsendPulseHtmlView> {
  static const _viewType = 'esendpulse/html';
  MethodChannel? _channel;

  void _created(int id) {
    _channel = MethodChannel('esendpulse/html_$id')
      ..setMethodCallHandler((call) async {
        if (call.method != 'post' || call.arguments is! Map) return;
        final args = call.arguments as Map;
        final kind = args['kind'];
        if (kind is String) widget.onMessage?.call(kind, args['value'] as String?);
      });
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final creation = {'html': widget.html, 'autoplay': widget.autoplay};
    final gestures = widget.interactive
        ? <Factory<OneSequenceGestureRecognizer>>{const Factory(EagerGestureRecognizer.new)}
        : const <Factory<OneSequenceGestureRecognizer>>{};
    final Widget view = switch (defaultTargetPlatform) {
      // Hybrid composition: the WebView sits in the real view hierarchy. The
      // texture modes draw a WebView blank on some GPUs and emulators, and a
      // message nobody can see is worse than a frame or two of cost.
      TargetPlatform.android => PlatformViewLink(
          viewType: _viewType,
          surfaceFactory: (context, controller) => AndroidViewSurface(
            controller: controller as AndroidViewController,
            gestureRecognizers: gestures,
            hitTestBehavior: PlatformViewHitTestBehavior.opaque,
          ),
          onCreatePlatformView: (params) => PlatformViewsService.initExpensiveAndroidView(
            id: params.id,
            viewType: _viewType,
            layoutDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
            creationParams: creation,
            creationParamsCodec: const StandardMessageCodec(),
            onFocus: () => params.onFocusChanged(true),
          )
            ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
            ..addOnPlatformViewCreatedListener(_created)
            ..create(),
        ),
      TargetPlatform.iOS => UiKitView(
          viewType: _viewType,
          creationParams: creation,
          creationParamsCodec: const StandardMessageCodec(),
          gestureRecognizers: gestures,
          onPlatformViewCreated: _created,
        ),
      _ => const SizedBox.shrink(),
    };
    return widget.interactive ? view : IgnorePointer(child: view);
  }
}
