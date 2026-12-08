import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core_storage/chat_store.dart';
import '../core_storage/contact_store.dart';
import '../services.dart';
import '../services/messaging.dart';
import 'chat_screen.dart';
import 'fields.dart';
import 'format.dart';
import 'new_group_screen.dart';
import 'theme.dart';

class ChatsTab extends StatefulWidget {
  const ChatsTab({super.key, required this.services});

  final Services services;

  @override
  State<ChatsTab> createState() => _ChatsTabState();
}

class _Row {
  final String id;
  final String type;
  final String title;
  final Message? last;
  final int unread;
  _Row(this.id, this.type, this.title, this.last, this.unread);
}

class _ChatsTabState extends State<ChatsTab> {
  List<_Row> _rows = [];
  final _search = TextEditingController();
  String _query = '';
  StreamSubscription? _sub;
  Timer? _debounce;

  String get _me => widget.services.api!.userId!;

  @override
  void initState() {
    super.initState();
    _sub = widget.services.messaging?.changes.listen((_) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 200), _load);
    });
    _load();
    widget.services.messaging?.refreshRequests();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final raw = (await widget.services.chat.listConversations()).where((r) => r['type'] != 'capture');
    final out = await Future.wait(raw.map((r) async {
      final id = r['id'] as String;
      final parts = await Future.wait([
        widget.services.messaging!.title(r),
        widget.services.chat.lastMessage(id),
        widget.services.chat.unreadCount(id, _me),
      ]);
      return _Row(id, r['type'] as String, parts[0] as String, parts[1] as Message?, parts[2] as int);
    }));
    if (mounted) setState(() => _rows = out);
  }

  List<_Row> get _filtered {
    if (_query.isEmpty) return _rows;
    final q = _query.toLowerCase();
    return _rows
        .where((r) => r.title.toLowerCase().contains(q) || _preview(r.last).toLowerCase().contains(q))
        .toList();
  }

  Future<void> _group() async {
    final cid = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => NewGroupScreen(services: widget.services)));
    if (cid != null && mounted) {
      await _load();
      final title = _rows.fold<String?>(null, (a, e) => e.id == cid ? e.title : a);
      _open(cid, title ?? 'Group');
    }
  }

  Future<void> _newChat() async {
    final contacts = await widget.services.contacts.list();
    if (!mounted) return;
    contacts.sort((a, b) => _name(a).toLowerCase().compareTo(_name(b).toLowerCase()));
    final c = await showModalBottomSheet<Contact>(
      context: context,
      backgroundColor: Palette.white,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => ListView(
        shrinkWrap: true,
        padding: EdgeInsets.only(top: 8, bottom: 8 + MediaQuery.viewPaddingOf(ctx).bottom),
        children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text('New chat', style: TextStyles.section)),
          if (contacts.isEmpty)
            Padding(padding: const EdgeInsets.all(16), child: Text('No contacts yet', style: TextStyles.body)),
          for (final ct in contacts)
            ListTile(
              leading: CircleAvatar(
                  backgroundColor: Palette.ink5,
                  child: Text(_name(ct)[0].toUpperCase(), style: TextStyles.tabActive)),
              title: Text(_name(ct), style: TextStyles.headline, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () => Navigator.of(context).pop(ct),
            ),
        ],
      ),
    );
    if (c == null || !mounted) return;
    final cid = await widget.services.messaging!.openDirect(c);
    if (mounted) _open(cid, _name(c));
  }

  String _name(Contact c) => c.displayName.isEmpty ? c.phone : c.displayName;

  void _open(String id, String title) => Navigator.of(context)
      .push(MaterialPageRoute(
          builder: (_) => ChatScreen(services: widget.services, conversationId: id, title: title)))
      .then((_) => _load());

  Widget _sheet(List<Widget> children) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: children),
        ),
      );

  Widget _bubble(String text) => Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 14),
        padding: const EdgeInsets.all(14),
        constraints: const BoxConstraints(maxHeight: 260),
        decoration: BoxDecoration(color: Palette.ink5, borderRadius: BorderRadius.circular(14)),
        child: SingleChildScrollView(child: Text(text.isEmpty ? '(no message)' : text, style: TextStyles.tabActive)),
      );

  Future<void> _request(ChatRequest r) async {
    final m = widget.services.messaging!;
    final accept = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Palette.white,
      isScrollControlled: true,
      builder: (c) => _sheet([
        Text('CHAT REQUEST', style: TextStyles.section),
        const SizedBox(height: 10),
        Text(r.name.isEmpty ? r.phone : r.name, style: TextStyles.headlineLead),
        Text('${r.phone} · ${chatListTime(r.at)}', style: TextStyles.meta),
        _bubble(r.text),
        Row(children: [
          Expanded(
              child: OutlinedButton(
                  onPressed: () => Navigator.pop(c, false),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48), side: const BorderSide(color: Palette.line)),
                  child: Text('Reject', style: TextStyles.tabActive))),
          const SizedBox(width: 12),
          Expanded(child: BlackButton(label: 'Accept', onTap: () => Navigator.pop(c, true))),
        ]),
      ]),
    );
    if (accept == null) return;
    try {
      if (accept) {
        final cid = await m.accept(r);
        if (mounted) _open(cid, r.name.isEmpty ? r.phone : r.name);
      } else {
        await m.reject(r);
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not update request')));
    }
  }

  Future<void> _sent(_Row r) async {
    final del = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Palette.white,
      builder: (c) => _sheet([
        Text('REQUEST SENT', style: TextStyles.section),
        const SizedBox(height: 10),
        Text(r.title, style: TextStyles.headlineLead),
        Text('Waiting for them to accept. You can send again from Contacts (3 per day).', style: TextStyles.meta),
        _bubble(r.last?.text ?? ''),
        BlackButton(label: 'Remove from my chats', onTap: () => Navigator.pop(c, true)),
      ]),
    );
    if (del == true) await widget.services.messaging!.deleteConversation(r.id);
  }

  String _preview(Message? m) {
    if (m == null) return 'No messages yet';
    switch (m.kind) {
      case 'image':
        return '📷 Photo';
      case 'video':
        return '🎥 Video';
      case 'audio':
        return '🎙 Audio';
      default:
        return m.text;
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _filtered;
    final reqs = _query.isEmpty ? widget.services.messaging?.requests ?? const <ChatRequest>[] : const <ChatRequest>[];
    return Scaffold(
      backgroundColor: Palette.white,
      floatingActionButton: FloatingActionButton(
        onPressed: _newChat,
        backgroundColor: Palette.black,
        child: const Icon(Icons.chat_bubble_outline, color: Palette.white, size: 22),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(color: Palette.ink5, borderRadius: BorderRadius.circular(20)),
              child: Row(children: [
                const Icon(Icons.search, size: 18, color: Palette.ink40),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _search,
                    style: TextStyles.tabActive,
                    cursorColor: Palette.black,
                    cursorWidth: 1.5,
                    onChanged: (v) => setState(() => _query = v.trim()),
                    decoration: const InputDecoration(
                        hintText: 'Search', border: InputBorder.none, isCollapsed: true),
                  ),
                ),
                TextButton.icon(
                  onPressed: _group,
                  icon: const Icon(Icons.group_add_outlined, size: 18, color: Palette.black),
                  label: Text('Group', style: TextStyles.tabActive),
                ),
              ]),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => widget.services.messaging!.refreshRequests(),
              child: rows.isEmpty && reqs.isEmpty
                  ? ListView(children: [
                      const SizedBox(height: 120),
                      Center(child: Text(_query.isEmpty ? 'No conversations yet' : 'No matches', style: TextStyles.body)),
                    ])
                  : ListView.separated(
                      itemCount: reqs.length + rows.length,
                      separatorBuilder: (_, _) => const Divider(height: 1, color: Palette.line, indent: 72),
                      itemBuilder: (_, i) => i < reqs.length ? _reqTile(reqs[i]) : _tile(rows[i - reqs.length]),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _reqTile(ChatRequest r) => ListTile(
        key: ValueKey('req${r.id}'),
        leading: const CircleAvatar(backgroundColor: Palette.black, child: Icon(Icons.person_add_alt, color: Palette.white, size: 20)),
        title: Row(children: [
          Expanded(child: Text(r.name.isEmpty ? r.phone : r.name, style: TextStyles.headline, maxLines: 1, overflow: TextOverflow.ellipsis)),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: const BoxDecoration(color: Palette.black, borderRadius: BorderRadius.all(Radius.circular(10))),
            child: Text('REQUEST', style: TextStyles.tag.copyWith(color: Palette.white)),
          ),
        ]),
        subtitle: Text('${r.phone} · ${r.text}', style: TextStyles.meta, maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: () => _request(r),
      );

  Widget _tile(_Row r) {
    return ListTile(
      key: ValueKey(r.id),
      leading: CircleAvatar(
          backgroundColor: Palette.ink5,
          child: Text(r.title.isEmpty ? '?' : r.title[0].toUpperCase(), style: TextStyles.tabActive)),
      title: Row(
        children: [
          Expanded(
              child: Text(r.title, style: TextStyles.headline, overflow: TextOverflow.ellipsis, maxLines: 1)),
          if (r.last != null)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(chatListTime(r.last!.createdAt),
                  style: TextStyles.tag.copyWith(color: r.unread > 0 ? Palette.black : Palette.ink40)),
            ),
        ],
      ),
      subtitle: Row(
        children: [
          Expanded(
              child: Text(r.type == 'request_out' ? 'Request sent · waiting — ${_preview(r.last)}' : _preview(r.last),
                  style: TextStyles.meta, overflow: TextOverflow.ellipsis, maxLines: 1)),
          if (r.unread > 0)
            Container(
              margin: const EdgeInsets.only(left: 8),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: const BoxDecoration(color: Palette.black,
                  borderRadius: BorderRadius.all(Radius.circular(10))),
              child: Text('${r.unread}', style: TextStyles.tag.copyWith(color: Palette.white)),
            ),
        ],
      ),
      onTap: () => r.type == 'request_out' ? _sent(r) : _open(r.id, r.title),
    );
  }
}
