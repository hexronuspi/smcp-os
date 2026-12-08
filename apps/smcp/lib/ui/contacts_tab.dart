import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../core_storage/contact_store.dart';
import '../services.dart';
import 'chat_screen.dart';
import 'fields.dart';
import 'theme.dart';

class ContactsTab extends StatefulWidget {
  const ContactsTab({super.key, required this.services});

  final Services services;

  @override
  State<ContactsTab> createState() => _ContactsTabState();
}

class _ContactsTabState extends State<ContactsTab> {
  final _search = TextEditingController();
  List<Contact> _contacts = [];
  final _intro = TextEditingController();
  Map<String, dynamic>? _found;
  bool _busy = false;
  String? _note;

  Services get s => widget.services;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _intro.dispose();
    super.dispose();
  }

  String _name(Contact c) => c.displayName.isEmpty ? c.phone : c.displayName;

  Future<void> _load() async {
    _contacts = await s.contacts.list();
    _contacts.sort((a, b) => _name(a).toLowerCase().compareTo(_name(b).toLowerCase()));
    if (mounted) setState(() {});
  }

  List<Contact> get _visible {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return _contacts;
    return _contacts.where((c) => _name(c).toLowerCase().contains(q) || c.phone.toLowerCase().contains(q)).toList();
  }

  Future<void> _lookup() async {
    final phone = _search.text.trim();
    if (phone.isEmpty) return;
    setState(() {
      _busy = true;
      _note = null;
      _found = null;
    });
    try {
      final r = await s.api!.lookup(phone);
      setState(() => r == null ? _note = 'No one found with that number' : _found = {...r, 'phone': phone});
    } catch (e) {
      setState(() => _note = e.toString().contains('429') ? 'Too many lookups, try later' : 'Lookup failed');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _request() async {
    final f = _found!;
    final text = _intro.text.trim();
    if (text.isEmpty) return setState(() => _note = 'Write a first message');
    setState(() => _busy = true);
    try {
      final name = (f['display_name'] as String?)?.isNotEmpty == true ? f['display_name'] as String : f['phone'] as String;
      await s.messaging!.sendRequest(f['id'] as String, base64.decode(f['identity_pub'] as String), name, text);
      _found = null;
      _search.clear();
      _intro.clear();
      _note = 'Request sent. It shows in Chats until they accept.';
    } on ApiException catch (e) {
      _note = e.status == 429
          ? 'Limit reached: 3 requests per person per day'
          : e.status == 409
              ? 'Already connected — open them from Contacts'
              : 'Request failed';
    } catch (_) {
      _note = 'Request failed';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _chat(Contact c) async {
    final cid = await s.messaging!.openDirect(c);
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ChatScreen(
            services: s, conversationId: cid, title: c.displayName.isEmpty ? c.phone : c.displayName)));
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Row(children: [
          Expanded(child: Field(controller: _search, label: 'Find by full phone number', keyboardType: TextInputType.phone)),
          const SizedBox(width: 8),
          SizedBox(
            height: 48,
            child: IconButton(
              onPressed: _busy ? null : _lookup,
              icon: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Palette.black))
                  : const Icon(Icons.search, color: Palette.black),
            ),
          ),
        ]),
        if (_note != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_note!, style: TextStyles.meta)),
        if (_found != null)
          ListTile(
            title: Text((_found!['display_name'] as String?)?.isNotEmpty == true ? _found!['display_name'] : _found!['phone'],
                style: TextStyles.headline),
            subtitle: Text(_found!['phone'], style: TextStyles.meta),
          ),
        if (_found != null)
          Row(children: [
            Expanded(child: Field(controller: _intro, label: 'First message (they see it with your request)')),
            const SizedBox(width: 8),
            TextButton(onPressed: _busy ? null : _request, child: Text('Send request', style: TextStyles.tabActive)),
          ]),
        Padding(padding: const EdgeInsets.fromLTRB(4, 16, 4, 6), child: Text('CONTACTS', style: TextStyles.section)),
        if (_visible.isEmpty) Padding(padding: const EdgeInsets.all(4), child: Text('No contacts yet', style: TextStyles.body)),
        for (final c in _visible)
          ListTile(
            key: ValueKey(c.userId),
            leading: CircleAvatar(
                backgroundColor: Palette.ink5,
                child: Text(_name(c)[0].toUpperCase(), style: TextStyles.tabActive)),
            title: Text(_name(c),
                style: TextStyles.headline, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(c.phone, style: TextStyles.meta, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.chevron_right, color: Palette.ink30),
            onTap: () => _chat(c),
          ),
      ],
    );
  }
}
