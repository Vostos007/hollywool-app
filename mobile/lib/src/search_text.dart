// Query normalization shared by the demo catalog (mirrors bff/src/hollywool_bff/search_text.py).

const _en = "`qwertyuiop[]asdfghjkl;'zxcvbnm,./";
const _ru = 'ёйцукенгшщзхъфывапролджэячсмитьбю.';

String normalize(String text) => text.toLowerCase().replaceAll('ё', 'е').trim();

List<String> tokens(String text) =>
    RegExp(r'[0-9a-zа-я]+').allMatches(normalize(text)).map((m) => m.group(0)!).toList();

/// "ghz;f" -> "пряжа" and back; null when nothing would change.
String? layoutSwap(String text) {
  final low = text.toLowerCase();
  final latin = low.runes.where((c) => c >= 0x61 && c <= 0x7A).length;
  final cyr = low.runes.where((c) => (c >= 0x430 && c <= 0x44F) || c == 0x451).length;
  String map(String from, String to) {
    final buf = StringBuffer();
    for (final ch in low.split('')) {
      final i = from.indexOf(ch);
      buf.write(i >= 0 ? to[i] : ch);
    }
    return buf.toString();
  }

  final String swapped;
  if (latin > 0 && cyr == 0) {
    swapped = map(_en, _ru);
  } else if (cyr > 0 && latin == 0) {
    swapped = map(_ru, _en);
  } else {
    return null;
  }
  return swapped == low ? null : normalize(swapped);
}
