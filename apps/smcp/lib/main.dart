import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'platform/notify.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initNotifications();
  runApp(const SmcpApp());
}
