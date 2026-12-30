/// Reads "20" as minutes, "20:30" as minutes and seconds, and "1:05:00" with
/// hours. Returns "H:MM:SS", or null if it is not a time above zero.
String? readDuration(String text) {
  final parts = text.trim().split(':').map(int.tryParse).toList();
  if (parts.length > 3 || parts.any((p) => p == null || p < 0)) return null;
  final [h, m, s] = switch (parts.length) {
    1 => [0, parts[0]!, 0],
    2 => [0, parts[0]!, parts[1]!],
    _ => [parts[0]!, parts[1]!, parts[2]!],
  };
  final total = Duration(hours: h, minutes: m, seconds: s);
  if (s > 59 || (h > 0 && m > 59) || total == Duration.zero) return null;
  String two(int n) => n.toString().padLeft(2, '0');
  return '${total.inHours}:${two(total.inMinutes % 60)}:${two(total.inSeconds % 60)}';
}
