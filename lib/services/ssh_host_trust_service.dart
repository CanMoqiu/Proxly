import '../widgets/app_buttons.dart';
import '../widgets/app_popup.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../app_navigator.dart';
import '../l10n/app_locale.dart';
import 'app_secure_storage.dart';
import 'connection_settings_store.dart';

class SshHostTrustService extends ChangeNotifier {
  SshHostTrustService._();
  @visibleForTesting
  SshHostTrustService.forTesting();

  static final instance = SshHostTrustService._();
  static const _storageKey = 'ssh_host_fingerprints';
  static const _rejectedKey = 'ssh_rejected_endpoints';
  final Set<String> _rejected = {};
  Future<void>? _rejectionsLoaded;

  Future<void> loadRejections() => _rejectionsLoaded ??= _loadRejections();

  Future<void> _loadRejections() async {
    try {
      final raw =
          await AppSecureStorage.read(_rejectedKey, preserveOnError: true);
      if (raw != null) {
        _rejected.addAll((jsonDecode(raw) as List).cast<String>());
      }
    } catch (_) {
      _rejectionsLoaded = null;
      rethrow;
    }
  }

  static String _endpoint(String host, int port) {
    final normalized =
        host.trim().toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');
    return normalized.contains(':')
        ? '[$normalized]:$port'
        : '$normalized:$port';
  }

  static String _profileEndpoint(String endpoint, String? deviceId) =>
      deviceId == null || deviceId == 'legacy'
          ? endpoint
          : '$deviceId|$endpoint';

  bool isRejected(String host, [int port = 22]) => _rejected.contains(
        _profileEndpoint(_endpoint(host, port),
            ConnectionSettingsStore.instance.activeDevice?.id),
      );

  final Map<String, Future<bool>> _pendingPrompts = {};

  Future<bool> verify(
    String host,
    int port,
    String algorithm,
    Uint8List fingerprintBytes, {
    bool requestTrust = false,
    bool allowPrompt = true,
    String? deviceId,
    int? expectedGeneration,
  }) async {
    final fingerprint = _standardSha256Fingerprint(fingerprintBytes);
    final endpoint = _endpoint(host, port);
    final key = _profileEndpoint(endpoint,
        deviceId ?? ConnectionSettingsStore.instance.activeDevice?.id);
    await loadRejections();
    if (_rejected.contains(key) && !requestTrust) return false;
    final trusted = await _readTrusted();
    if (expectedGeneration != null) {
      ConnectionSettingsStore.instance
          .requireDeviceGeneration(expectedGeneration);
    }
    final previous = trusted[key];
    if (previous != null &&
        previous['algorithm'] == algorithm &&
        previous['fingerprint'] == fingerprint &&
        !_rejected.contains(key)) {
      return true;
    }

    if (!allowPrompt) return false;
    final promptKey = '$key|$algorithm|$fingerprint';
    final existing = _pendingPrompts[promptKey];
    if (existing != null) return existing;

    final prompt = _promptAndStore(
      endpoint: endpoint,
      key: key,
      expectedGeneration: expectedGeneration,
      algorithm: algorithm,
      fingerprint: fingerprint,
      previous: previous,
    );
    _pendingPrompts[promptKey] = prompt;
    try {
      return await prompt;
    } finally {
      _pendingPrompts.remove(promptKey);
    }
  }

  Future<int> trustedHostCount() async => (await _readTrusted()).length;

  Future<void> clearAll() async {
    await AppSecureStorage.delete(_storageKey, preserveOnError: true);
    await AppSecureStorage.delete(_rejectedKey, preserveOnError: true);
    _rejected.clear();
    _rejectionsLoaded = null;
    notifyListeners();
  }

  Future<bool> _promptAndStore({
    required String endpoint,
    required String key,
    required int? expectedGeneration,
    required String algorithm,
    required String fingerprint,
    required Map<String, dynamic>? previous,
  }) async {
    final context = rootNavigatorKey.currentContext;
    if (context == null) return false;
    final changed = previous != null;
    final accepted = await AppPopup.dialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AppDialog(
        title: Text(tr(changed ? 'SSH 身份指纹已变化' : '确认 SSH 设备身份')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(changed
                    ? '设备指纹与此前记录不一致。可能是路由器重装或更新，也可能存在冒充风险。请确认后再继续。'
                    : '首次连接此 SSH 设备。请确认该指纹属于你的路由器，确认前不会发送 SSH 密码。'),
              ),
              const SizedBox(height: 14),
              _TrustDetail(label: tr('设备'), value: endpoint),
              _TrustDetail(label: tr('算法'), value: algorithm),
              if (changed)
                _TrustDetail(
                  label: tr('旧指纹'),
                  value: previous['fingerprint']?.toString() ?? '',
                  warning: true,
                ),
              _TrustDetail(
                label: tr(changed ? '新指纹' : 'SHA-256 指纹'),
                value: fingerprint,
                warning: changed,
              ),
            ],
          ),
        ),
        actions: [
          AppActionButton(
            variant: AppButtonVariant.text,
            onPressed: () => AppPopup.close(dialogContext, false),
            child: Text(tr('取消')),
          ),
          AppActionButton(
            onPressed: () => AppPopup.close(dialogContext, true),
            child: Text(tr(changed ? '信任新指纹并继续' : '信任并继续')),
          ),
        ],
      ),
    );
    // A suppressed or unavailable route is not an explicit refusal.
    if (accepted == null) return false;
    if (expectedGeneration != null) {
      ConnectionSettingsStore.instance
          .requireDeviceGeneration(expectedGeneration);
    }
    if (!accepted) {
      // A refusal survives polling and app restarts; only an explicit review
      // may prompt again. It never replaces an already trusted fingerprint.
      _rejected.add(key);
      notifyListeners();
      await AppSecureStorage.write(_rejectedKey, jsonEncode(_rejected.toList()),
          preserveOnError: true);
      return false;
    }

    final trusted = await _readTrusted();
    trusted[key] = {
      'algorithm': algorithm,
      'fingerprint': fingerprint,
    };
    await AppSecureStorage.write(_storageKey, jsonEncode(trusted),
        preserveOnError: true);
    _rejected.remove(key);
    await AppSecureStorage.write(_rejectedKey, jsonEncode(_rejected.toList()),
        preserveOnError: true);
    notifyListeners();
    return true;
  }

  Future<Map<String, Map<String, dynamic>>> _readTrusted() async {
    final raw = await AppSecureStorage.read(_storageKey, preserveOnError: true);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return decoded.map((key, value) {
        final entry = value is Map
            ? Map<String, dynamic>.from(value)
            : <String, dynamic>{};
        return MapEntry(key.toString(), entry);
      });
    } catch (_) {
      return {};
    }
  }

  static String _standardSha256Fingerprint(Uint8List bytes) {
    final decoded = utf8.decode(bytes, allowMalformed: true).trim();
    if (RegExp(r'^SHA256:[A-Za-z0-9+/_=-]+$').hasMatch(decoded)) {
      return decoded;
    }
    if (RegExp(r'^[A-Za-z0-9+/_-]{40,}={0,2}$').hasMatch(decoded)) {
      return 'SHA256:$decoded';
    }
    return 'SHA256:${base64Encode(bytes).replaceAll('=', '')}';
  }
}

class _TrustDetail extends StatelessWidget {
  const _TrustDetail({
    required this.label,
    required this.value,
    this.warning = false,
  });

  final String label;
  final String value;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: warning ? colors.error : colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 3),
          SelectableText(
            value,
            style: TextStyle(
              fontSize: 12,
              color: warning ? colors.error : colors.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}
