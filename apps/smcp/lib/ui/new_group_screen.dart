import 'package:material_ui/material_ui.dart';

import '../core_storage/contact_store.dart';
import '../services.dart';
import 'fields.dart';
import 'theme.dart';

class NewGroupScreen extends StatefulWidget {
  const NewGroupScreen({super.key, required this.services});

  final Services services;

  @override
  State<NewGroupScreen> createState() => _NewGroupScreenState();
}

class _NewGroupScreenState extends State<NewGroupScreen> {
  final _name = TextEditingController();
  final _picked = <String>{};
  List<Contact> _contacts = [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.services.contacts.list().then((c) => setState(() => _contacts = c));
  }

  Future<void> _create() async {
    final members = _contacts.where((c) => _picked.contains(c.userId)).toList();
    if (_name.text.trim().isEmpty || members.isEmpty) return;
    setState(() => _busy = true);
    try {
      final cid = await widget.services.messaging!.createGroup(_name.text.trim(), members);
      if (mounted) Navigator.of(context).pop(cid);
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not create group')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Palette.white,
        elevation: 0,
        iconTheme: const IconThemeData(color: Palette.black),
        shape: const Border(bottom: BorderSide(color: Palette.line)),
        title: Text('New group', style: TextStyles.headline),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(padding: const EdgeInsets.all(12), child: Field(controller: _name, label: 'Group name')),
            Expanded(
              child: ListView(
                children: [
                  for (final c in _contacts)
                    CheckboxListTile(
                      value: _picked.contains(c.userId),
                      activeColor: Palette.black,
                      title: Text(c.displayName.isEmpty ? c.phone : c.displayName, style: TextStyles.headline),
                      subtitle: Text(c.phone, style: TextStyles.meta),
                      onChanged: (v) => setState(() => v == true ? _picked.add(c.userId) : _picked.remove(c.userId)),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: BlackButton(label: 'Create group', busy: _busy, onTap: _create),
            ),
          ],
        ),
      ),
    );
  }
}
