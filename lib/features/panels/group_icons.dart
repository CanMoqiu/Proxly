import 'dart:typed_data';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/connection_settings_store.dart';
import '../../services/zashboard_config_validator.dart';
import '../../services/zashboard_settings_import_service.dart';

class GroupIcons {
  static const key = 'config/icon-reflect-list';
  static final _emoji =
      RegExp(r'[\u{1F000}-\u{1FAFF}\u2600-\u27BF\uFE0F\u20E3]', unicode: true);
  static final _flag = RegExp(r'^[\u{1F1E6}-\u{1F1FF}]{2}$', unicode: true);

  static String? flag(String name) =>
      name.characters.where(_flag.hasMatch).firstOrNull;

  static Widget emojiText(String emoji, {required double size}) {
    if (_flag.hasMatch(emoji)) {
      final code =
          String.fromCharCodes(emoji.runes.map((rune) => rune - 0x1F1E6 + 65));
      final index = _FlagAtlas.indices[code];
      if (index != null) {
        return _FlagAtlas(emoji: emoji, index: index, size: size);
      }
    }
    return Text(emoji, style: TextStyle(fontSize: size));
  }

  static (String, String?) label(String name) {
    final parts = name.characters;
    final title = parts.where((s) => !_emoji.hasMatch(s)).join().trim();
    return (title, parts.where(_emoji.hasMatch).firstOrNull);
  }

  static Map<String, Map<String, dynamic>> parse(String raw) {
    final root = jsonDecode(raw);
    if (root is! Map) return {};
    ZashboardConfigValidator.validateStructure(root);
    final value = root[key];
    final items = value is String ? jsonDecode(value) : value;
    if (items is! List) return {};
    return {
      for (final item in items.whereType<Map<String, dynamic>>())
        if (item['name'] is String &&
            item['icon'] is String &&
            (item['icon'] as String).isNotEmpty)
          item['name']: item
    };
  }

  static String? _lastRaw;
  static Map<String, Map<String, dynamic>> _lastIcons = const {};
  static final _images = <String, Uint8List>{};
  static Uint8List _bytes(String src) {
    final cached = _images.remove(src);
    if (cached != null) return _images[src] = cached;
    final bytes = UriData.parse(src).contentAsBytes();
    if (bytes.length > 512 * 1024) return bytes;
    if (_images.length >= 12) _images.remove(_images.keys.first);
    return _images[src] = bytes;
  }

  static Map<String, Map<String, dynamic>> read(
      SharedPreferences prefs, String? id) {
    try {
      final raw =
          prefs.getString(ZashboardSettingsImportService.storageKeyFor(id)) ??
              '{}';
      if (raw != _lastRaw) {
        final parsed = parse(raw);
        _lastIcons = Map.unmodifiable(parsed.map((key, value) =>
            MapEntry(key, Map<String, dynamic>.unmodifiable(value))));
        _lastRaw = raw;
      }
      return _lastIcons;
    } on FormatException {
      return {};
    }
  }

  static bool isImageUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty;
  }

  /// Merge by exact group name without replacing unrelated panel preferences.
  static Future<Map<String, Map<String, dynamic>>> mergeOverrides({
    required String? device,
    required int generation,
    required Map<String, String?> changes,
  }) async {
    final store = ConnectionSettingsStore.instance;
    final prefs = await SharedPreferences.getInstance();
    final storageKey = ZashboardSettingsImportService.storageKeyFor(device);
    final oldRaw = prefs.getString(storageKey);
    final raw =
        mergedSnapshot(oldRaw, changes, token: (await store.load()).token);
    store.requireDeviceGeneration(generation);
    if (device != store.activeDevice?.id ||
        prefs.getString(storageKey) != oldRaw) {
      throw StateError('Panel settings changed');
    }
    await ZashboardSettingsImportService.commit(
        prefs, storageKey, oldRaw, raw, generation);
    return parse(raw);
  }

  static String mergedSnapshot(String? oldRaw, Map<String, String?> changes,
      {required String token}) {
    final root = jsonDecode(oldRaw ?? '{}');
    if (root is! Map<String, dynamic>) {
      throw const FormatException('Invalid panel settings');
    }
    final value = root[key];
    List entries = const [];
    try {
      final decoded = value is String ? jsonDecode(value) : value;
      if (decoded is List) entries = decoded;
    } on FormatException {
      // A new valid edit repairs a corrupt list without dropping other settings.
    }

    final items = <dynamic>[];
    final pending = Map<String, String?>.of(changes);
    for (final item in entries) {
      final group = item is Map ? item['name'] : null;
      if (group is! String || !changes.containsKey(group)) {
        items.add(item);
        continue;
      }
      final icon = pending.remove(group);
      if (icon != null) {
        items.add(
            {'name': group, 'icon': icon, 'uuid': item['uuid'] ?? _newId()});
      }
    }
    for (final entry in pending.entries) {
      if (entry.value != null) {
        items.add({'name': entry.key, 'icon': entry.value, 'uuid': _newId()});
      }
    }

    final encoded = jsonEncode(items);
    if (!ZashboardSettingsImportService.isSafeDisplayValue(encoded, token)) {
      throw const FormatException('Unsafe group icon settings');
    }
    final next = {...root, key: encoded};
    ZashboardConfigValidator.validateStructure(next);
    final raw = jsonEncode(next);
    if (utf8.encode(raw).length > ZashboardConfigValidator.maxBytes) {
      throw const FormatException('Panel settings exceed the size limit');
    }
    return raw;
  }

  static String _newId() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex =
        bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  static TextSpan path(
    List<String> names, {
    required Map<String, Map<String, dynamic>> overrides,
    required Map<String, dynamic> catalog,
  }) {
    return TextSpan(
      children: [
        for (final (index, name) in names.indexed) ...[
          if (index > 0) const TextSpan(text: ' → '),
          ..._labelSpans(name, overrides, catalog),
        ],
      ],
    );
  }

  static List<InlineSpan> _labelSpans(
    String name,
    Map<String, Map<String, dynamic>> overrides,
    Map<String, dynamic> catalog,
  ) {
    final icon = marker(name, overrides: overrides, catalog: catalog);
    if (icon == null) return [TextSpan(text: name)];
    return [
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: icon,
      ),
      TextSpan(text: label(name).$1),
    ];
  }

  static Widget? marker(
    String name, {
    required Map<String, Map<String, dynamic>> overrides,
    required Map<String, dynamic> catalog,
  }) {
    final item = catalog[name];
    final controllerIcon = item is Map ? item['icon'] : null;
    final override = overrides[name]?['icon'];
    bool supported(Object? value) =>
        value is String &&
        (isImageUrl(value) || value.startsWith('data:image/'));
    final source = supported(override)
        ? override as String
        : supported(controllerIcon)
            ? controllerIcon as String
            : null;
    final (_, emoji) = label(name);
    if (source == null && emoji == null) return null;
    final fallback =
        emoji == null ? const SizedBox.shrink() : emojiText(emoji, size: 12);
    return ExcludeSemantics(
      child: _InlineIconGap(
        child: image(source, fallback, size: 16),
      ),
    );
  }

  static Widget image(String? src, Widget fallback, {double? size}) {
    if (src == null) return fallback;
    Widget error(BuildContext context, Object error, StackTrace? trace) =>
        fallback;
    Widget placeholder(BuildContext context) => fallback;
    Widget frame(
            BuildContext context, Widget child, int? frame, bool synchronous) =>
        synchronous || frame != null ? child : fallback;
    try {
      if (src.startsWith('data:image/svg+xml,')) {
        final raw = src.substring('data:image/svg+xml,'.length);
        return SvgPicture.string(
          raw.trimLeft().startsWith('<') ? raw : Uri.decodeComponent(raw),
          width: size,
          height: size,
          placeholderBuilder: placeholder,
          errorBuilder: error,
        );
      }
      if (src.startsWith('data:image/') && src.contains(';base64,')) {
        final bytes = _bytes(src);
        if (src.startsWith('data:image/svg+xml')) {
          return SvgPicture.memory(bytes,
              width: size,
              height: size,
              placeholderBuilder: placeholder,
              errorBuilder: error);
        }
        return Image.memory(bytes,
            width: size,
            height: size,
            fit: BoxFit.contain,
            cacheWidth: 96,
            frameBuilder: frame,
            errorBuilder: error);
      }
      if (isImageUrl(src)) {
        if (Uri.parse(src).path.toLowerCase().endsWith('.svg')) {
          return SvgPicture.network(src,
              width: size,
              height: size,
              placeholderBuilder: placeholder,
              errorBuilder: error);
        }
        return Image.network(src,
            width: size,
            height: size,
            fit: BoxFit.contain,
            cacheWidth: 96,
            frameBuilder: frame,
            errorBuilder: error);
      }
    } on FormatException {
      return fallback;
    }
    return fallback;
  }
}

/// The gap belongs to the displayed image. A pending or failed image uses no space.
class _InlineIconGap extends SingleChildRenderObjectWidget {
  const _InlineIconGap({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderInlineIconGap(Directionality.of(context));

  @override
  void updateRenderObject(
      BuildContext context, _RenderInlineIconGap renderObject) {
    renderObject.direction = Directionality.of(context);
  }
}

class _RenderInlineIconGap extends RenderShiftedBox {
  _RenderInlineIconGap(this._direction) : super(null);

  TextDirection _direction;
  set direction(TextDirection value) {
    if (value == _direction) return;
    _direction = value;
    markNeedsLayout();
  }

  static const _gap = 3.0;
  double _gapFor(Size size) => size.isEmpty ? 0 : _gap;

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final measured = child!.getDryLayout(constraints.loosen());
    return constraints
        .constrain(Size(measured.width + _gapFor(measured), measured.height));
  }

  @override
  void performLayout() {
    final icon = child!;
    icon.layout(constraints.loosen(), parentUsesSize: true);
    final gap = _gapFor(icon.size);
    size = constraints.constrain(Size(icon.size.width + gap, icon.size.height));
    (icon.parentData! as BoxParentData).offset =
        Offset(_direction == TextDirection.rtl ? gap : 0, 0);
  }
}

// The PNG uses a 16-column grid of 64 × 48 pixels, in this region order.
// Using raster assets keeps native flag rendering independent of system fonts.
class _FlagAtlas extends StatelessWidget {
  const _FlagAtlas(
      {required this.emoji, required this.index, required this.size});

  static const _columns = 16;
  static const _tileWidth = 64.0;
  static const _tileHeight = 48.0;
  static const _regionOrder = 'AC AD AE AF AG AI AL AM AO AQ AR AS AT AU AW AX '
      'AZ BA BB BD BE BF BG BH BI BJ BL BM BN BO BQ BR '
      'BS BT BV BW BY BZ CA CC CD CF CG CH CI CK CL CM '
      'CN CO CP CR CU CV CW CX CY CZ DE DG DJ DK DM DO '
      'DZ EA EC EE EG EH ER ES ET EU FI FJ FK FM FO FR '
      'GA GB GD GE GF GG GH GI GL GM GN GP GQ GR GS GT '
      'GU GW GY HK HM HN HR HT HU IC ID IE IL IM IN IO '
      'IQ IR IS IT JE JM JO JP KE KG KH KI KM KN KP KR '
      'KW KY KZ LA LB LC LI LK LR LS LT LU LV LY MA MC '
      'MD ME MF MG MH MK ML MM MN MO MP MQ MR MS MT MU '
      'MV MW MX MY MZ NA NC NE NF NG NI NL NO NP NR NU '
      'NZ OM PA PE PF PG PH PK PL PM PN PR PS PT PW PY '
      'QA RE RO RS RU RW SA SB SC SD SE SG SH SI SJ SK '
      'SL SM SN SO SR SS ST SV SX SY SZ TA TC TD TF TG '
      'TH TJ TK TL TM TN TO TR TT TV TW TZ UA UG UM UN '
      'US UY UZ VA VC VE VG VI VN VU WF WS XK YE YT ZA '
      'ZM ZW';

  static final indices = {
    for (final (index, code) in _regionOrder.split(' ').indexed) code: index,
  };
  static final _rows = (indices.length + _columns - 1) ~/ _columns;

  final String emoji;
  final int index;
  final double size;

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.textScalerOf(context).scale(size);
    final column = index % _columns;
    final row = index ~/ _columns;
    return SizedBox(
      width: height * _tileWidth / _tileHeight,
      height: height,
      child: FittedBox(
        child: Image.asset(
          'assets/fonts/ProxlyFlags.png',
          key: ValueKey(emoji),
          width: _tileWidth,
          height: _tileHeight,
          fit: BoxFit.none,
          alignment: Alignment(
            2 * column / (_columns - 1) - 1,
            2 * row / (_rows - 1) - 1,
          ),
          excludeFromSemantics: true,
          errorBuilder: (context, error, stackTrace) => Text(emoji),
        ),
      ),
    );
  }
}
