import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import '../../services/zashboard_settings_import_service.dart';
import 'dart:convert';

class ProxyLatency {
  int _low = 400, _medium = 800;
  void configure(SharedPreferences prefs, String? id) {
    final values = ZashboardSettingsImportService.display(prefs, id);
    _low = int.parse(values[ZashboardSettingsImportService.low]!);
    _medium = int.parse(values[ZashboardSettingsImportService.medium]!);
  }

  Color color(BuildContext context, int ms) =>
      AppPalette.of(context).latency(ms, low: _low, medium: _medium);

  static const providerPrefix = '\u0000provider:';
  static String providerKey(String provider, String node) =>
      '$providerPrefix${jsonEncode([provider, node])}';

  final _samples = <String, int>{};
  int? operator [](String name) => _samples[name];
  void record(String name, int delay) => _samples[name] = delay;

  // Nested groups share the history of their current outbound.
  static String? target(Map<String, dynamic> catalog, String name) {
    final seen = <String>{};
    while (seen.add(name)) {
      final item = catalog[name];
      if (item is! Map) return name;
      final type = item['type']?.toString().toLowerCase();
      if (const {'reject', 'rejectdrop', 'reject-drop', 'block'}
          .contains(type)) {
        return null;
      }
      final next = item['now'];
      if (next is! String || next.isEmpty || !catalog.containsKey(next)) {
        return name;
      }
      name = next;
    }
    return null;
  }

  // A catalog snapshot is authoritative, including a failed last probe.
  void reconcile(Map<String, dynamic> catalog,
      {required bool providers, bool afterTest = false}) {
    // A group can reference a node omitted from the top-level catalog.
    final retained = <String>{
      if (afterTest) ...catalog.keys,
      if (afterTest)
        for (final node in catalog.values.whereType<Map>())
          if (node['all'] case final List members)
            ...members.whereType<String>(),
    };
    _samples.removeWhere((key, _) =>
        key.startsWith(providerPrefix) == providers && !retained.contains(key));
    for (final entry in catalog.entries) {
      final node = entry.value;
      final history = node is Map ? node['history'] : null;
      final last = history is List ? history.lastOrNull : null;
      if (last is Map && last['delay'] is int) record(entry.key, last['delay']);
    }
  }
}
