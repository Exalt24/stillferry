/// A size in the words a phone's storage screen uses (1 MB is 1,000,000 bytes).
String formatBytes(int bytes) {
  if (bytes < 1000) return '$bytes B';
  const units = <String>['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1000;
  var unit = 0;
  while (value >= 999.5 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  final text = value >= 9.95
      ? value.round().toString()
      : value.toStringAsFixed(1);
  return '$text ${units[unit]}';
}

String itemCount(int n) => n == 1 ? '1 item' : '$n items';
