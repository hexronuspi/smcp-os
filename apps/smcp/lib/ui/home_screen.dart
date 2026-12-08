import 'package:material_ui/material_ui.dart';

import '../services.dart';
import 'admin_tab.dart';
import 'chats_tab.dart';
import 'contacts_tab.dart';
import 'settings_screen.dart';
import 'theme.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.services, required this.onLock});

  final Services services;
  final VoidCallback onLock;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final admin = widget.services.api?.isAdmin ?? false;
    final tabs = <_Tab>[
      _Tab('Chats', Icons.chat_bubble_outline, ChatsTab(services: widget.services)),
      _Tab('Contacts', Icons.people_outline, ContactsTab(services: widget.services)),
      if (admin) _Tab('Admin', Icons.shield_outlined, AdminTab(services: widget.services)),
      _Tab('Settings', Icons.settings_outlined, SettingsTab(services: widget.services)),
    ];
    final i = _tab.clamp(0, tabs.length - 1);
    final wide = Layout.isWide(context);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Container(
              height: Layout.headerHeight,
              padding: EdgeInsets.symmetric(horizontal: wide ? 24 : 12),
              decoration: const BoxDecoration(
                color: Palette.white,
                border: Border(bottom: BorderSide(color: Palette.line)),
              ),
              child: Row(
                children: [
                  Image.asset('assets/logo.png', width: 28, height: 28),
                  const SizedBox(width: 10),
                  Text(tabs[i].label, style: TextStyles.headline),
                  const Spacer(),
                  IconButton(
                    onPressed: widget.onLock,
                    icon: const Icon(Icons.lock_outline, size: 20, color: Palette.ink60),
                    tooltip: 'Lock',
                  ),
                ],
              ),
            ),
            Expanded(child: IndexedStack(index: i, children: [for (final t in tabs) t.body])),
            Container(
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: Palette.line))),
              child: Row(
                children: [
                  for (var n = 0; n < tabs.length; n++)
                    Expanded(
                      child: InkWell(
                        onTap: () => setState(() => _tab = n),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Column(
                            children: [
                              Icon(tabs[n].icon, size: 22, color: n == i ? Palette.black : Palette.ink40),
                              const SizedBox(height: 2),
                              Text(tabs[n].label, style: n == i ? TextStyles.tabActive : TextStyles.tab),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tab {
  final String label;
  final IconData icon;
  final Widget body;
  const _Tab(this.label, this.icon, this.body);
}
