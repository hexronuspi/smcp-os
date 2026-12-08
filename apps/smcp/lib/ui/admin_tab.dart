import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../services.dart';
import 'admin_safety.dart';
import 'fields.dart';
import 'pin_gate.dart';
import 'telemetry_screen.dart';
import 'theme.dart';

class AdminTab extends StatefulWidget {
  const AdminTab({super.key, required this.services});

  final Services services;

  @override
  State<AdminTab> createState() => _AdminTabState();
}

class _AdminTabState extends State<AdminTab> {
  int _view = 0;
  List<dynamic> _users = [];
  List<dynamic> _audit = [];
  final _phone = TextEditingController();
  final _name = TextEditingController();
  String? _invite;
  bool _busy = false;

  Services get s => widget.services;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      _users = await s.api!.adminUsers();
      _audit = await s.api!.adminAudit();
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _add() async {
    final phone = _phone.text.trim();
    if (phone.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _invite = null;
    });
    try {
      final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final sig = s.vault.sign(Uint8List.fromList(utf8.encode('$phone|${_name.text.trim()}|$ts')));
      final code = await s.api!.addUser(phone: phone, displayName: _name.text.trim(), ts: ts, sig: sig);
      setState(() {
        _invite = code;
        _phone.clear();
        _name.clear();
      });
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Add failed: $e')));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: SegmentedTabs(
            labels: const ['People', 'Add', 'Audit', 'Safety'],
            selected: _view,
            onChanged: (v) => setState(() => _view = v),
          ),
        ),
        Expanded(
            child: switch (_view) {
          1 => _addView(),
          2 => _auditView(),
          3 => AdminSafety(services: s),
          _ => _usersView()
        }),
      ],
    );
  }

  Widget _usersView() => RefreshIndicator(
        onRefresh: _load,
        child: ListView.separated(
          itemCount: _users.length,
          separatorBuilder: (_, _) => const Divider(height: 1, color: Palette.line),
          itemBuilder: (_, i) {
            final u = _users[i] as Map<String, dynamic>;
            final online = u['online'] == true;
            final name = (u['display_name'] as String?)?.isNotEmpty == true
                ? u['display_name'] as String
                : u['phone'] as String;
            return ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              leading: Stack(children: [
                CircleAvatar(
                    backgroundColor: Palette.ink5,
                    child: Text(name.isEmpty ? '?' : name[0].toUpperCase(), style: TextStyles.tabActive)),
                if (online)
                  const Positioned(
                    right: 0,
                    bottom: 0,
                    child: CircleAvatar(radius: 6, backgroundColor: Palette.white,
                        child: CircleAvatar(radius: 4, backgroundColor: Palette.online)),
                  ),
              ]),
              title: Text(name, style: TextStyles.headline, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                  '${u['phone']}${u['is_admin'] == true ? ' · admin' : ''} · ${online ? 'online' : _seen(u['last_seen'])}',
                  style: TextStyles.meta, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: const Icon(Icons.chevron_right, color: Palette.ink30),
              onTap: () async {
                if (!await requirePin(context, s, subtitle: 'Unlock telemetry')) return;
                if (!mounted) return;
                Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => TelemetryScreen(services: s, userId: u['id'] as String, title: name)));
              },
            );
          },
        ),
      );

  String _seen(Object? iso) =>
      iso == null ? 'never' : 'seen ${DateTime.parse(iso as String).toLocal().toString().substring(0, 16)}';

  Widget _addView() => ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Text('Create a one-time, 24h invite bound to this number.', style: TextStyles.body),
          const SizedBox(height: 12),
          Field(controller: _phone, label: 'Phone number', keyboardType: TextInputType.phone),
          Field(controller: _name, label: 'Display name (optional)'),
          BlackButton(label: 'Generate invite', busy: _busy, onTap: _add),
          if (_invite != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('INVITE CODE', style: TextStyles.section),
                const SizedBox(height: 4),
                SelectableText(_invite!, style: TextStyles.display),
              ]),
            ),
        ],
      );

  Widget _auditView() => ListView.separated(
        itemCount: _audit.length,
        separatorBuilder: (_, _) => const Divider(height: 1, color: Palette.line),
        itemBuilder: (_, i) {
          final a = _audit[i] as Map<String, dynamic>;
          return ListTile(
            title: Text(a['action'] as String? ?? '', style: TextStyles.headline),
            subtitle: Text('${a['detail'] ?? ''} · ${a['created_at'] ?? ''}', style: TextStyles.meta),
          );
        },
      );

}
