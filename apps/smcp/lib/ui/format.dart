String _two(int n) => n.toString().padLeft(2, '0');

String clockTime(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

bool sameDay(DateTime a, DateTime b) => _sameDay(a, b);

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String daySeparator(DateTime t) {
  final now = DateTime.now();
  if (_sameDay(t, now)) return 'Today';
  if (_sameDay(t, now.subtract(const Duration(days: 1)))) return 'Yesterday';
  if (now.difference(t).inDays < 7) return _days[t.weekday - 1];
  return '${_two(t.day)}/${_two(t.month)}/${t.year % 100}';
}

String chatListTime(DateTime t) {
  final now = DateTime.now();
  if (_sameDay(t, now)) return clockTime(t);
  if (_sameDay(t, now.subtract(const Duration(days: 1)))) return 'Yesterday';
  if (now.difference(t).inDays < 7) return _days[t.weekday - 1];
  return '${_two(t.day)}/${_two(t.month)}/${t.year % 100}';
}

String lastSeen(bool online, DateTime? t) {
  if (online) return 'online';
  if (t == null) return '';
  final now = DateTime.now();
  if (_sameDay(t, now)) return 'last seen today at ${clockTime(t)}';
  if (_sameDay(t, now.subtract(const Duration(days: 1)))) return 'last seen yesterday at ${clockTime(t)}';
  return 'last seen ${_two(t.day)}/${_two(t.month)} at ${clockTime(t)}';
}
