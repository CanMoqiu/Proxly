import 'package:pinyin/pinyin.dart';

final _hanText = RegExp(r'\p{Script=Han}+', unicode: true);
final _labelDecoration = RegExp(r'[^\p{L}\p{N}]', unicode: true);

/// Orders app-setting labels while keeping their displayed text and values.
List<T> sortOptionsByLabel<T>(Iterable<T> options, String Function(T) label) {
  final entries = [
    for (final (index, option) in options.indexed)
      (index: index, option: option, key: _sortKey(label(option))),
  ];
  entries.sort((left, right) {
    final comparison = left.key.compareTo(right.key);
    return comparison == 0 ? left.index.compareTo(right.index) : comparison;
  });
  return [for (final entry in entries) entry.option];
}

String _sortKey(String label) {
  final narrowText = String.fromCharCodes(label.runes
      .map((rune) => rune >= 0xff01 && rune <= 0xff5e ? rune - 0xfee0 : rune));
  final key = narrowText
      .replaceAllMapped(_hanText, (match) => _pinyin(match.group(0)!))
      .toLowerCase()
      .replaceAll(_labelDecoration, '');
  return key.isEmpty ? '\uFFFF' : key;
}

String _pinyin(String text) {
  try {
    return PinyinHelper.getPinyin(text, separator: '');
  } on PinyinException {
    return text.runes.map((rune) {
      final character = String.fromCharCode(rune);
      final readings = PinyinHelper.convertToPinyinArray(
          character, PinyinFormat.WITHOUT_TONE);
      return readings.firstOrNull ?? character;
    }).join();
  }
}
