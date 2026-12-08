import 'dart:async';
import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../core_storage/chat_store.dart';
import '../services.dart';
import 'format.dart';
import 'media_view.dart';
import 'pin_gate.dart';
import 'theme.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen(
      {super.key, required this.services, required this.conversationId, required this.title});

  final Services services;
  final String conversationId;
  final String title;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _picker = ImagePicker();
  List<Message> _messages = [];
  StreamSubscription? _sub;
  StreamSubscription? _typingSub;
  StreamSubscription? _presenceSub;
  Timer? _typingClear;
  String _presence = '';
  bool _peerTyping = false;
  bool _sending = false;
  bool _group = false;
  bool _atBottom = true;
  String? _peerId;
  int _limit = 50;
  bool _loadingMore = false;

  String get _me => widget.services.api!.userId!;

  @override
  void initState() {
    super.initState();
    widget.services.messaging?.activeConversationId = widget.conversationId;
    _sub = widget.services.messaging?.changes.listen((c) {
      if (c == null || c == widget.conversationId) _load();
    });
    _typingSub = widget.services.messaging?.typing.listen((c) {
      if (c == widget.conversationId) _onPeerTyping();
    });
    _presenceSub = widget.services.messaging?.presence.listen((p) {
      if (!mounted || _peerId == null || p['user_id'] != _peerId) return;
      final seen = p['last_seen'] == null ? null : DateTime.parse(p['last_seen'] as String).toLocal();
      setState(() => _presence = lastSeen(p['online'] == true, seen));
    });
    _scroll.addListener(_onScroll);
    _load();
    _initPeer();
  }

  @override
  void dispose() {
    if (widget.services.messaging?.activeConversationId == widget.conversationId) {
      widget.services.messaging?.activeConversationId = null;
    }
    _sub?.cancel();
    _typingSub?.cancel();
    _presenceSub?.cancel();
    _typingClear?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.position.pixels <= 60 && !_loadingMore && _messages.length >= _limit) {
      _loadingMore = true;
      _limit += 50;
      _load(keepPosition: true).whenComplete(() => _loadingMore = false);
    }
    final atBottom = _scroll.position.pixels >= _scroll.position.maxScrollExtent - 40;
    if (atBottom != _atBottom) setState(() => _atBottom = atBottom);
  }

  Future<void> _initPeer() async {
    final members = await widget.services.chat.members(widget.conversationId);
    _group = members.length > 2;
    if (!_group) {
      _peerId = members.firstWhere((m) => m != _me, orElse: () => '');
      if (_peerId!.isNotEmpty) _refreshPresence();
    }
  }

  Future<void> _refreshPresence() async {
    try {
      final p = await widget.services.api!.presence(_peerId!);
      final seen = p['last_seen'] == null ? null : DateTime.parse(p['last_seen'] as String).toLocal();
      if (mounted) setState(() => _presence = lastSeen(p['online'] == true, seen));
    } catch (_) {}
  }

  void _onPeerTyping() {
    setState(() => _peerTyping = true);
    _typingClear?.cancel();
    _typingClear = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _peerTyping = false);
    });
  }

  Future<void> _load({bool keepPosition = false}) async {
    final m = await widget.services.chat.listMessages(widget.conversationId, limit: _limit);
    if (!mounted) return;
    final oldMax = _scroll.hasClients ? _scroll.position.maxScrollExtent : 0.0;
    setState(() => _messages = m);
    widget.services.messaging?.markConversationRead(widget.conversationId);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final max = _scroll.position.maxScrollExtent;
      _scroll.jumpTo(keepPosition ? max - oldMax : max);
    });
  }

  void _typingPing() => widget.services.messaging?.sendTyping(widget.conversationId);

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    _input.clear();
    try {
      await widget.services.messaging!.sendText(widget.conversationId, text);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Failed to send')));
    }
    if (mounted) setState(() => _sending = false);
  }

  static const _videoExt = {'mp4', 'mov', 'mkv', 'webm', 'avi', '3gp', 'm4v'};

  Future<void> _attach() async {
    try {
      final x = await _picker.pickMedia(imageQuality: 80);
      if (x == null) return;
      final ext = x.name.split('.').last.toLowerCase();
      final video = _videoExt.contains(ext) || (x.mimeType?.startsWith('video') ?? false);
      final bytes = await x.readAsBytes();
      await widget.services.messaging!.sendMedia(widget.conversationId, bytes, video ? 'video' : 'image');
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not attach')));
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text(_group ? 'Delete group?' : 'Delete chat?', style: TextStyles.headline),
              content: Text(
                  _group
                      ? 'Removes the group and all its messages for every member. Only the group creator can do this.'
                      : 'Removes this chat and contact from both phones. To talk again, a new request is needed.',
                  style: TextStyles.body),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c), child: Text('Cancel', style: TextStyles.tab)),
                TextButton(onPressed: () => Navigator.pop(c, true), child: Text('Delete', style: TextStyles.tabActive)),
              ],
            ));
    if (ok != true || !mounted || !await requirePin(context, widget.services, subtitle: 'Confirm delete') || !mounted) return;
    try {
      await widget.services.messaging!.deleteConversation(widget.conversationId);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(e is ApiException && e.status == 403 ? 'Only the group creator can delete this group' : 'Delete failed')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sub = _peerTyping ? 'typing…' : _presence;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Palette.white,
        elevation: 0,
        iconTheme: const IconThemeData(color: Palette.black),
        shape: const Border(bottom: BorderSide(color: Palette.line)),
        titleSpacing: 0,
        actions: [
          PopupMenuButton<int>(
            icon: const Icon(Icons.more_vert, color: Palette.black),
            color: Palette.white,
            onSelected: (_) => _delete(),
            itemBuilder: (_) => [
              PopupMenuItem(value: 0, child: Text(_group ? 'Delete group for everyone' : 'Delete chat for both', style: TextStyles.tabActive)),
            ],
          ),
        ],
        title: Row(
          children: [
            Stack(children: [
              CircleAvatar(
                  radius: 18,
                  backgroundColor: Palette.ink5,
                  child: Text(widget.title.isEmpty ? '?' : widget.title[0].toUpperCase(),
                      style: TextStyles.tabActive)),
              if (_presence == 'online')
                const Positioned(
                  right: 0,
                  bottom: 0,
                  child: CircleAvatar(radius: 5, backgroundColor: Palette.white,
                      child: CircleAvatar(radius: 3.5, backgroundColor: Palette.online)),
                ),
            ]),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(widget.title,
                      style: TextStyles.headline, overflow: TextOverflow.ellipsis, maxLines: 1),
                  if (sub.isNotEmpty)
                    Text(sub,
                        style: TextStyles.meta.copyWith(
                            color: _peerTyping
                                ? Palette.online
                                : (_presence == 'online' ? Palette.online : Palette.ink40)),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1),
                ],
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _messages.isEmpty
                  ? Center(child: Text('Say hello', style: TextStyles.body))
                  : Stack(
                      children: [
                        ListView.builder(
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                          itemCount: _messages.length,
                          itemBuilder: (_, i) => _item(i),
                        ),
                        if (!_atBottom)
                          Positioned(
                            right: 12,
                            bottom: 8,
                            child: GestureDetector(
                              onTap: () => _scroll.jumpTo(_scroll.position.maxScrollExtent),
                              child: Container(
                                width: 40,
                                height: 40,
                                decoration: const BoxDecoration(
                                    color: Palette.white, shape: BoxShape.circle,
                                    boxShadow: [BoxShadow(color: Palette.line, blurRadius: 6)]),
                                child: const Icon(Icons.keyboard_arrow_down, color: Palette.ink60),
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
            _composer(),
          ],
        ),
      ),
    );
  }

  Widget _composer() => Container(
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: Palette.line))),
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
        child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(minHeight: 40),
                  padding: const EdgeInsets.only(left: 4, right: 8),
                  decoration: BoxDecoration(
                    color: Palette.ink5,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      IconButton(
                        onPressed: _attach,
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.add_circle_outline, color: Palette.ink60),
                        tooltip: 'Attach photo or video',
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          child: TextField(
                            controller: _input,
                            minLines: 1,
                            maxLines: 5,
                            style: TextStyles.tabActive,
                            cursorWidth: 1.5,
                            cursorColor: Palette.black,
                            onChanged: (_) => _typingPing(),
                            decoration: const InputDecoration(
                                hintText: 'Message',
                                border: InputBorder.none,
                                isCollapsed: true),
                            onSubmitted: (_) => _send(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: _sending ? null : _send,
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: const BoxDecoration(color: Palette.black, shape: BoxShape.circle),
                  child: const Icon(Icons.arrow_upward, color: Palette.white, size: 20),
                ),
              ),
            ],
          ),
      );

  Widget _item(int i) {
    final m = _messages[i];
    final prev = i > 0 ? _messages[i - 1] : null;
    final newDay = prev == null || !sameDay(prev.createdAt, m.createdAt);
    final grouped = prev != null && !newDay && prev.sender == m.sender;
    return Column(children: [if (newDay) _daySep(m.createdAt), _bubble(m, grouped)]);
  }

  Widget _daySep(DateTime t) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(color: Palette.ink5, borderRadius: BorderRadius.circular(10)),
            child: Text(daySeparator(t), style: TextStyles.tag.copyWith(color: Palette.ink60)),
          ),
        ),
      );

  Widget _bubble(Message m, bool grouped) {
    final mine = m.sender == _me;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: EdgeInsets.only(top: grouped ? 1 : 3, bottom: 1),
        padding: m.isMedia
            ? const EdgeInsets.all(3)
            : const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
        decoration: BoxDecoration(
          color: mine ? Palette.black : Palette.ink5,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (m.isMedia) _media(m, mine),
            if (m.text.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(left: m.isMedia ? 6 : 0, right: m.isMedia ? 6 : 0, top: m.isMedia ? 4 : 0),
                child: Text(m.text,
                    style: TextStyles.body
                        .copyWith(color: mine ? Palette.white : Palette.black, fontSize: 14, height: 1.25)),
              ),
            Padding(
              padding: EdgeInsets.only(left: m.isMedia ? 6 : 0, right: m.isMedia ? 6 : 0, top: 1),
              child: _meta(m, mine),
            ),
          ],
        ),
      ),
    );
  }

  Widget _media(Message m, bool mine) {
    final path = m.mediaPath;
    if (path == null) return const SizedBox.shrink();
    Widget child;
    if (m.kind == 'image') {
      child = Image.file(File(path), fit: BoxFit.cover, cacheWidth: 600,
          errorBuilder: (_, _, _) => const SizedBox(height: 60, child: Icon(Icons.broken_image)));
    } else {
      child = Container(
        color: Palette.ink40,
        alignment: Alignment.center,
        child: const Padding(
            padding: EdgeInsets.all(28),
            child: Icon(Icons.play_circle_outline, color: Palette.white, size: 44)),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: GestureDetector(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => MediaView(path: path, video: m.kind == 'video'))),
        child: ConstrainedBox(constraints: const BoxConstraints(maxHeight: 240), child: child),
      ),
    );
  }

  Widget _meta(Message m, bool mine) {
    final color = mine ? Palette.white.withValues(alpha: 0.6) : Palette.ink40;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(clockTime(m.createdAt),
            style: TextStyles.meta.copyWith(color: color, fontSize: 10, height: 1)),
        if (mine) ...[const SizedBox(width: 3), _tick(m.state)],
      ],
    );
  }

  Widget _tick(int state) {
    final faint = Palette.white.withValues(alpha: 0.6);
    if (state < 0) return const Icon(Icons.error_outline, size: 12, color: Color(0xFFFF6B6B));
    if (state == 0) return Icon(Icons.schedule, size: 11, color: faint);
    if (state >= 3) return const Icon(Icons.done_all, size: 12, color: Palette.read);
    if (state == 2) return Icon(Icons.done_all, size: 12, color: faint);
    return Icon(Icons.check, size: 12, color: faint);
  }
}
