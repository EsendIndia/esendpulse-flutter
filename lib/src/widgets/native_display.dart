import 'dart:async';

import 'package:flutter/material.dart';

import '../client.dart';
import '../models.dart';

/// Fill one of the app's own containers with the best unit for [slot].
///
/// Nothing here decides when to appear: the app already decided, by putting
/// the widget in its layout. An empty slot draws nothing at all, so it looks
/// exactly like a slot the app never filled rather than a broken one.
///
/// The impression is recorded once the unit has actually been laid out on
/// screen, not when it was fetched.
class EsendPulseNativeDisplay extends StatefulWidget {
  const EsendPulseNativeDisplay({super.key, required this.slot, this.onOpen, this.builder});

  final String slot;

  /// The person tapped a unit with a link. Route [url] from here.
  final void Function(NativeItem item, String url)? onOpen;

  /// Draw the unit yourself. Call `open` with the item tapped and `dismiss`
  /// to clear the slot; the SDK reports both.
  final Widget Function(
    BuildContext context,
    NativeUnit unit,
    void Function(NativeItem item) open,
    VoidCallback dismiss,
  )? builder;

  @override
  State<EsendPulseNativeDisplay> createState() => _EsendPulseNativeDisplayState();
}

class _EsendPulseNativeDisplayState extends State<EsendPulseNativeDisplay> {
  NativeUnit? _unit;
  bool _reported = false;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(EsendPulseNativeDisplay old) {
    super.didUpdateWidget(old);
    if (old.slot != widget.slot) unawaited(_load());
  }

  Future<void> _load() async {
    final units = await EsendPulse.maybeInstance?.nativeUnits(widget.slot);
    if (!mounted) return;
    setState(() {
      _unit = units == null || units.isEmpty ? null : units.first;
      _reported = false;
      _page = 0;
    });
  }

  void _open(NativeItem item) {
    final unit = _unit;
    if (unit == null) return;
    unawaited(EsendPulse.maybeInstance?.nativeClicked(unit.id));
    final url = item.ctaUrl;
    if (url != null && url.isNotEmpty) widget.onOpen?.call(item, url);
  }

  void _dismiss() {
    final unit = _unit;
    if (unit == null) return;
    unawaited(EsendPulse.maybeInstance?.nativeDismissed(unit.id));
    setState(() => _unit = null);
  }

  @override
  Widget build(BuildContext context) {
    final unit = _unit;
    if (unit == null || unit.items.isEmpty) return const SizedBox.shrink();
    if (!_reported) {
      _reported = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(_unit, unit)) unawaited(EsendPulse.maybeInstance?.nativeShown(unit.id));
      });
    }
    final custom = widget.builder;
    if (custom != null) return custom(context, unit, _open, _dismiss);

    final scheme = Theme.of(context).colorScheme;
    final Widget body = switch (unit.layout) {
      NativeLayout.carousel => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 300,
              child: PageView.builder(
                itemCount: unit.items.length,
                onPageChanged: (index) => setState(() => _page = index),
                itemBuilder: (_, index) => _Item(item: unit.items[index], onOpen: _open, overlay: true),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < unit.items.length; i++)
                    Container(
                      width: 6,
                      height: 6,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i == _page ? scheme.primary : scheme.outlineVariant,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      NativeLayout.banner => _Item(item: unit.items.first, onOpen: _open, compact: true),
      NativeLayout.card => _Item(item: unit.items.first, onOpen: _open),
    };

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          body,
          Positioned(
            top: 4,
            right: 4,
            child: IconButton(
              tooltip: 'Close',
              visualDensity: VisualDensity.compact,
              iconSize: 16,
              onPressed: _dismiss,
              icon: const Icon(Icons.close),
            ),
          ),
        ],
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({required this.item, required this.onOpen, this.compact = false, this.overlay = false});

  final NativeItem item;
  final void Function(NativeItem item) onOpen;
  final bool compact;
  final bool overlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final image = item.imageUrl;
    final hasCta = (item.ctaLabel ?? '').isNotEmpty && (item.ctaUrl ?? '').isNotEmpty;
    final text = Padding(
      padding: EdgeInsets.fromLTRB(16, compact ? 12 : 14, 40, compact ? 12 : 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (item.title.isNotEmpty) Text(item.title, style: theme.textTheme.titleSmall),
          if (item.body.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              item.body,
              maxLines: compact ? 2 : 4,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
          if (hasCta) ...[
            const SizedBox(height: 8),
            FilledButton(onPressed: () => onOpen(item), child: Text(item.ctaLabel!)),
          ],
        ],
      ),
    );

    return InkWell(
      onTap: (item.ctaUrl ?? '').isEmpty ? null : () => onOpen(item),
      child: compact || image == null
          ? text
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (overlay)
                  Expanded(child: Image.network(image, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox()))
                else
                  AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Image.network(image, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox()),
                  ),
                text,
              ],
            ),
    );
  }
}
