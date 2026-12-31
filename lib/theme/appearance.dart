import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum TabMotion {
  none('无动画'),
  slide('滑动'),
  fade('淡入淡出');

  const TabMotion(this.label);
  final String label;
}

enum GlassLevel {
  gaussian('3', '标准'),
  strong('2', '增强');

  const GlassLevel(this.code, this.label);
  final String code;
  final String label;
}

@immutable
class Appearance {
  const Appearance({
    this.black = false,
    this.floating = false,
    this.motion = TabMotion.none,
    this.glass = GlassLevel.gaussian,
  });

  static const preferenceKey = 'appearance_v1';
  static const defaultColor = '2196F3';
  static const defaultBlue = Colors.blue;
  static final current = ValueNotifier(const Appearance());
  static final _format = RegExp(
      r'^(system|[0-9A-F]{6}):[01]:([01]|[01]:[0-2]:[123]|[01]:[0-2]:[0-2]:(0|8[05]|9[05]|1[0-2][05]|130):[0-2])$');

  final bool black;
  final bool floating;
  final TabMotion motion;
  final GlassLevel glass;

  String get encoded =>
      '$defaultColor:${black ? 1 : 0}:${floating ? 1 : 0}:${motion.index}:${glass.code}';

  Appearance copyWith(
          {bool? black,
          bool? floating,
          TabMotion? motion,
          GlassLevel? glass}) =>
      Appearance(
        black: black ?? this.black,
        floating: floating ?? this.floating,
        motion: motion ?? this.motion,
        glass: glass ?? this.glass,
      );

  static bool valid(Object? value) =>
      value is String && _format.hasMatch(value);

  static Appearance decode(Object? value) {
    if (!valid(value)) return const Appearance();
    final parts = (value as String).split(':');
    // Accept the legacy color field but always use the app palette.
    if (parts.length == 3) {
      // Ignore the retired icon flag in earlier UI previews.
      return Appearance(black: parts[1] == '1');
    }
    return Appearance(
        black: parts[1] == '1',
        floating: parts[2] == '1',
        motion: TabMotion.values[int.parse(parts[3])],
        // Legacy off and standard both migrate to Gaussian glass.
        glass: GlassLevel.values.firstWhere((level) => level.code == parts[4],
            orElse: () => GlassLevel.gaussian));
  }

  static Future<void> restore(SharedPreferences? prefs) async {
    current.value = decode(prefs?.get(preferenceKey));
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(preferenceKey, encoded)) {
      throw StateError('Cannot save appearance');
    }
    current.value = this;
  }
}
