import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../client.dart';
import '../models.dart';

/// A drop-in app inbox: tabs, cards, carousels, a button per card, swipe to
/// clear, pull to refresh and paging. The same tray the web widget shows.
///
/// Optional. An app with its own look calls `EsendPulse.instance.inbox()` and
/// draws the cards however it likes.
class EsendPulseInbox extends StatefulWidget {
  const EsendPulseInbox({super.key, this.onOpen, this.pageSize = 20, this.emptyText = 'No messages yet'});

  /// A card, slide or button with a link was tapped. Route [url] from here.
  final void Function(InboxMessage message, String url)? onOpen;
  final int pageSize;
  final String emptyText;

  @override
  State<EsendPulseInbox> createState() => _EsendPulseInboxState();
}

class _EsendPulseInboxState extends State<EsendPulseInbox> {
  final _scroll = ScrollController();
  List<InboxCategory> _categories = const [];
  String? _tab;
  List<InboxMessage> _messages = const [];
  Map<String, int> _unreadByCategory = const {};
  int _unread = 0;
  bool _loading = true;
  bool _failed = false;
  bool _loadingMore = false;
  bool _hasMore = true;

  EsendPulse? get _client => EsendPulse.maybeInstance;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 400) unawaited(_loadMore());
    });
    unawaited(_client?.inboxCategories().then((list) {
      if (mounted && list != null) setState(() => _categories = list);
    }));
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final page = await _client?.inbox(limit: widget.pageSize, category: _tab);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = page == null;
      if (page == null) return;
      _messages = page.messages;
      _unread = page.unread;
      _unreadByCategory = page.unreadByCategory;
      _hasMore = page.messages.length >= widget.pageSize;
    });
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _messages.isEmpty) return;
    _loadingMore = true;
    final page = await _client?.inbox(limit: widget.pageSize, before: _messages.last.createdAt, category: _tab);
    _loadingMore = false;
    if (!mounted || page == null) return;
    setState(() {
      _messages = [..._messages, ...page.messages];
      _hasMore = page.messages.length >= widget.pageSize;
    });
  }

  void _select(String? tab) {
    if (tab == _tab) return;
    setState(() {
      _tab = tab;
      _loading = true;
      _messages = const [];
    });
    unawaited(_refresh());
  }

  void _markRead(InboxMessage message) {
    if (message.read) return;
    setState(() {
      _messages = [for (final m in _messages) m.id == message.id ? m.copyWith(read: true) : m];
      _unread = (_unread - 1).clamp(0, 1 << 30);
      final category = message.category;
      if (category != null && (_unreadByCategory[category] ?? 0) > 0) {
        _unreadByCategory = {..._unreadByCategory, category: _unreadByCategory[category]! - 1};
      }
    });
  }

  void _open(InboxMessage message, String? url) {
    unawaited(_client?.clickInboxMessage(message.id));
    _markRead(message);
    if (url != null && url.isNotEmpty) widget.onOpen?.call(message, url);
  }

  void _dismiss(InboxMessage message) {
    unawaited(_client?.dismissInboxMessage(message.id));
    _markRead(message);
    setState(() => _messages = _messages.where((m) => m.id != message.id).toList());
  }

  Future<void> _markAllRead() async {
    final ok = await _client?.markInboxRead(category: _tab) ?? false;
    if (ok) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tabUnread = _tab == null ? _unread : (_unreadByCategory[_tab] ?? 0);
    return Column(
      children: [
        if (_categories.isNotEmpty || tabUnread > 0)
          SizedBox(
            height: 48,
            child: Row(
              children: [
                Expanded(
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    children: [
                      if (_categories.isNotEmpty) ...[
                        _Tab(label: 'All', count: _unread, selected: _tab == null, onTap: () => _select(null)),
                        for (final c in _categories)
                          _Tab(
                            label: c.name,
                            count: _unreadByCategory[c.key] ?? 0,
                            selected: _tab == c.key,
                            onTap: () => _select(c.key),
                          ),
                      ],
                    ],
                  ),
                ),
                if (tabUnread > 0)
                  TextButton(onPressed: _markAllRead, child: const Text('Mark all read')),
              ],
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _messages.isEmpty
                    ? ListView(
                        children: [
                          const SizedBox(height: 120),
                          Center(
                            child: Text(
                              _failed ? 'Messages could not be loaded. Pull down to try again.' : widget.emptyText,
                              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      )
                    : ListView.separated(
                        controller: _scroll,
                        physics: const AlwaysScrollableScrollPhysics(),
                        itemCount: _messages.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final message = _messages[index];
                          return Dismissible(
                            key: ValueKey(message.id),
                            direction: DismissDirection.endToStart,
                            onDismissed: (_) => _dismiss(message),
                            background: ColoredBox(
                              color: theme.colorScheme.errorContainer,
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: Padding(
                                  padding: const EdgeInsets.only(right: 20),
                                  child: Text('Clear', style: TextStyle(color: theme.colorScheme.onErrorContainer)),
                                ),
                              ),
                            ),
                            child: _InboxCard(message: message, onOpen: (url) => _open(message, url)),
                          );
                        },
                      ),
          ),
        ),
      ],
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({required this.label, required this.count, required this.selected, required this.onTap});

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: selected ? scheme.primary : Colors.transparent, width: 2)),
        ),
        child: Text(
          count > 0 ? '$label ($count)' : label,
          style: TextStyle(
            color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

class _InboxCard extends StatefulWidget {
  const _InboxCard({required this.message, required this.onOpen});

  final InboxMessage message;
  final void Function(String? url) onOpen;

  @override
  State<_InboxCard> createState() => _InboxCardState();
}

class _InboxCardState extends State<_InboxCard> {
  int _slide = 0;
  bool _copied = false;
  Timer? _copiedTimer;

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  Future<void> _cta(InboxCta cta) async {
    if (cta.kind == InboxCtaKind.open) {
      widget.onOpen(cta.value);
      return;
    }
    widget.onOpen(null);
    try {
      await Clipboard.setData(ClipboardData(text: cta.value));
    } catch (_) {
      return;
    }
    if (!mounted) return;
    setState(() => _copied = true);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final slides = [
      InboxSlide(title: message.title, body: message.body, imageUrl: message.imageUrl, url: message.url),
      if (message.layout == InboxLayout.carousel) ...message.slides,
    ];
    final current = slides[_slide.clamp(0, slides.length - 1)];
    final cta = message.cta;

    return InkWell(
      onTap: () => widget.onOpen(current.url ?? message.url),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6, right: 8),
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: message.read ? Colors.transparent : scheme.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        current.title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: message.read ? FontWeight.w500 : FontWeight.w700,
                        ),
                      ),
                      if (current.body.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(current.body, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _age(message.createdAt),
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
            if (slides.length > 1 || current.imageUrl != null) ...[
              const SizedBox(height: 10),
              AspectRatio(
                aspectRatio: 16 / 9,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: slides.length > 1
                      ? PageView.builder(
                          itemCount: slides.length,
                          onPageChanged: (index) => setState(() => _slide = index),
                          itemBuilder: (_, index) => _Picture(url: slides[index].imageUrl),
                        )
                      : _Picture(url: current.imageUrl),
                ),
              ),
              if (slides.length > 1)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < slides.length; i++)
                        Container(
                          width: 6,
                          height: 6,
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: i == _slide ? scheme.primary : scheme.outlineVariant,
                          ),
                        ),
                    ],
                  ),
                ),
            ],
            if (cta != null && cta.label.isNotEmpty) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => _cta(cta),
                child: Text(_copied ? 'Copied' : (cta.kind == InboxCtaKind.copy ? '${cta.label}: ${cta.value}' : cta.label)),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _age(DateTime at) {
    final elapsed = DateTime.now().difference(at);
    if (elapsed.inMinutes < 1) return 'now';
    if (elapsed.inHours < 1) return '${elapsed.inMinutes}m';
    if (elapsed.inDays < 1) return '${elapsed.inHours}h';
    if (elapsed.inDays < 7) return '${elapsed.inDays}d';
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final local = at.toLocal();
    return '${local.day} ${months[local.month - 1]}';
  }
}

class _Picture extends StatelessWidget {
  const _Picture({required this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest);
    final src = url;
    if (src == null) return placeholder;
    return Image.network(src, fit: BoxFit.cover, errorBuilder: (_, __, ___) => placeholder);
  }
}
