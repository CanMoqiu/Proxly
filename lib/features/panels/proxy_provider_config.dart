import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:yaml/yaml.dart';

import '../../services/clash_config_file_service.dart';
import '../../services/connection_settings_store.dart';

class ProxyProviderConfig {
  // Retain only the order of the provider names from the active source.
  static Future<List<String>> load() async {
    final store = ConnectionSettingsStore.instance;
    final generation = store.deviceGeneration;
    final settings = await store.load();
    if (!settings.routerTool.supportsSshManagement ||
        settings.sshPassword.isEmpty ||
        store.isDemo) {
      return const [];
    }
    return store.runRemoteOperation(() async {
      final config = await ClashConfigFileService.getActiveConfig();
      final path = config.file?.path ?? config.subscription?.generatedPath;
      if (path == null) return const <String>[];
      final bytes = await ClashConfigFileService.readFileBytes(path);
      return compute(_parseBytes, bytes, debugLabel: 'proxy-provider-order');
    }, expectedGeneration: generation);
  }

  static List<String> _parseBytes(Uint8List bytes) =>
      parse(utf8.decode(bytes, allowMalformed: true));

  static List<String> parse(String source) {
    final root = loadYaml(source);
    final providers = root is Map ? root['proxy-providers'] : null;
    if (providers is! Map) return const [];
    return providers.keys.whereType<String>().toList();
  }
}
