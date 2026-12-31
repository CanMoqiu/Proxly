import '../core/files/cache_guard.dart';
import '../l10n/app_locale.dart';
import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:math';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:archive/archive_io.dart' show InputFileStream;
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'connection_settings_store.dart';
import 'package:archive/archive.dart';

import '../features/web_panel/geoip_cache.dart';
import 'version_comparator.dart';
import 'web_panel_flag_font.dart';
import 'controller_connection_state.dart';

part '../features/web_panel/controller_bridge.dart';
part '../features/web_panel/panel_servers.dart';
part '../features/web_panel/panel_scripts.dart';

class WebPanelVersionInfo {
  final String tag;
  final String downloadUrl;
  final String sha256;

  const WebPanelVersionInfo({
    required this.tag,
    required this.downloadUrl,
    required this.sha256,
  });
}

class WebPanelArchiveEntry {
  const WebPanelArchiveEntry({required this.file, required this.path});

  final ArchiveFile file;
  final String path;
}

class WebPanelService {
  static const builtinVersion = 'v3.30.0';
  static const builtinAssetPath = 'assets/web_panel';
  static const maxArchiveBytes = 50 * 1024 * 1024;
  static const maxArchiveEntries = 2000;
  static const maxArchiveFileBytes = 20 * 1024 * 1024;
  static const maxArchiveExtractedBytes = 100 * 1024 * 1024;
  static const maxArchiveCompressionRatio = 100;
  static const _prefVersion = 'webpanel_version';
  static const _prefPath = 'webpanel_path';
  static const _prefLastBuiltinVersion = 'webpanel_last_builtin_version';

  static int _compareVersionTags(String? a, String? b) {
    final left = _versionParts(a);
    final right = _versionParts(b);
    final length = left.length > right.length ? left.length : right.length;
    for (var i = 0; i < length; i++) {
      final l = i < left.length ? left[i] : 0;
      final r = i < right.length ? right[i] : 0;
      if (l != r) return l.compareTo(r);
    }
    return 0;
  }

  static List<int> _versionParts(String? tag) {
    if (tag == null || tag.isEmpty) return const [0];
    final matches = RegExp(r'\d+').allMatches(tag);
    final parts = matches.map((m) => int.tryParse(m.group(0)!) ?? 0).toList();
    return parts.isEmpty ? const [0] : parts;
  }

  static String? _safeArchivePath(String rawName) {
    if (rawName.isEmpty) return null;
    final name = rawName.replaceAll('\\', '/');
    if (name.startsWith('/') ||
        name.startsWith('//') ||
        RegExp(r'^[A-Za-z]:').hasMatch(name)) {
      return null;
    }

    final parts = <String>[];
    for (final part in name.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') return null;
      parts.add(part);
    }
    if (parts.isEmpty) return null;
    return parts.join('/');
  }

  static List<WebPanelArchiveEntry> validateArchive(Archive archive,
      {String Function(String) message = tr}) {
    if (archive.length > maxArchiveEntries) {
      throw FormatException(message('发布包文件数量超过 2000 项'));
    }

    final rawEntries = <WebPanelArchiveEntry>[];
    final rawPaths = <String>{};
    for (final file in archive) {
      if (file.name.isEmpty || file.size < 0) {
        throw FormatException(message('发布包包含异常条目'));
      }
      if (file.isSymbolicLink) {
        throw FormatException(message('发布包包含不支持的符号链接: ${file.name}'));
      }
      final safeName = _safeArchivePath(file.name);
      if (safeName == null) {
        throw FormatException(message('发布包包含不安全路径: ${file.name}'));
      }
      if (!rawPaths.add(safeName.toLowerCase())) {
        throw FormatException(message('发布包包含重复路径: ${file.name}'));
      }
      rawEntries.add(WebPanelArchiveEntry(file: file, path: safeName));
    }

    String? prefix;
    for (final entry in rawEntries) {
      final slash = entry.path.indexOf('/');
      if (slash < 1) continue;
      final candidate = entry.path.substring(0, slash + 1);
      final root = candidate.substring(0, candidate.length - 1);
      if (rawEntries.every(
        (other) => other.path == root || other.path.startsWith(candidate),
      )) {
        prefix = candidate;
      }
      break;
    }

    final validated = <WebPanelArchiveEntry>[];
    final pathKinds = <String, bool>{};
    var extractedBytes = 0;
    for (final entry in rawEntries) {
      final file = entry.file;
      var name = entry.path;
      if (prefix != null && name == prefix.substring(0, prefix.length - 1)) {
        continue;
      }
      if (prefix != null && name.startsWith(prefix)) {
        name = name.substring(prefix.length);
      }
      if (name.isEmpty) continue;
      final safeName = _safeArchivePath(name);
      if (safeName == null) {
        throw FormatException(message('发布包包含不安全路径: ${file.name}'));
      }

      if (file.isFile) {
        if (file.size > maxArchiveFileBytes) {
          throw FormatException(message('发布包中的单个文件超过 20 MB: ${file.name}'));
        }
        extractedBytes += file.size;
        if (extractedBytes > maxArchiveExtractedBytes) {
          throw FormatException(message('发布包解压后的总大小超过 100 MB'));
        }
        final compressedBytes = file.rawContent?.length ?? file.size;
        if (file.size > 0 &&
            (compressedBytes <= 0 ||
                file.size / compressedBytes > maxArchiveCompressionRatio)) {
          throw FormatException(message('发布包包含异常压缩文件: ${file.name}'));
        }
      }

      final normalized = safeName.toLowerCase();
      if (pathKinds.containsKey(normalized)) {
        throw FormatException(message('发布包包含重复路径: ${file.name}'));
      }
      final parts = normalized.split('/');
      for (var i = 1; i < parts.length; i++) {
        final parent = parts.take(i).join('/');
        if (pathKinds[parent] == true) {
          throw FormatException(message('发布包包含冲突路径: ${file.name}'));
        }
      }
      if (file.isFile &&
          pathKinds.keys.any((path) => path.startsWith('$normalized/'))) {
        throw FormatException(message('发布包包含冲突路径: ${file.name}'));
      }
      pathKinds[normalized] = file.isFile;
      validated.add(WebPanelArchiveEntry(file: file, path: safeName));
    }
    return validated;
  }

  static Future<void> _downloadArchive(
    WebPanelVersionInfo info,
    File zipFile,
    void Function(double progress) onProgress,
  ) async {
    _validateGitHubReleaseDownloadUrl(info.downloadUrl);
    if (zipFile.existsSync()) await zipFile.delete();
    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(info.downloadUrl));
      final response =
          await client.send(request).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw Exception(tr('下载失败 (${response.statusCode})'));
      }

      final total = response.contentLength ?? 0;
      if (total > maxArchiveBytes) {
        throw Exception(tr('发布包超过 50 MB，已停止下载'));
      }
      int received = 0;
      final output = await zipFile.open(mode: FileMode.write);
      try {
        await for (final chunk
            in response.stream.timeout(const Duration(seconds: 30))) {
          received += chunk.length;
          if (received > maxArchiveBytes) {
            throw Exception(tr('发布包超过 50 MB，已停止下载'));
          }
          // Bound pending writes to one chunk on slower mobile storage.
          await output.writeFrom(chunk);
          if (total > 0) onProgress(received / total * 0.75);
        }
      } finally {
        await output.close();
      }
    } catch (_) {
      if (zipFile.existsSync()) await zipFile.delete();
      onProgress(0);
      rethrow;
    } finally {
      client.close();
    }
  }

  static Future<String?> getInstalledVersion() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_prefVersion);
  }

  static Future<String?> getInstalledPath() async {
    final prefs = await SharedPreferences.getInstance();
    final path = prefs.getString(_prefPath);
    final version = prefs.getString(_prefVersion);

    final lastBuiltinVersion = prefs.getString(_prefLastBuiltinVersion);
    if (lastBuiltinVersion != builtinVersion) {
      await _clearInstalledPanel(prefs);
      await prefs.setString(_prefLastBuiltinVersion, builtinVersion);
      return null;
    }

    if (path != null && Directory(path).existsSync()) {
      if (_compareVersionTags(version, builtinVersion) >= 0) return path;

      await _clearInstalledPanel(prefs);
    }
    return null;
  }

  static Future<void> _clearInstalledPanel(
    SharedPreferences prefs,
  ) async {
    await prefs.remove(_prefPath);
    await prefs.remove(_prefVersion);
    // Reclaim obsolete directories during manual cleanup, never by a stored path.
  }

  static Future<String> getActiveVersion() async {
    final installedPath = await getInstalledPath();
    if (installedPath == null) return builtinVersion;
    return await getInstalledVersion() ?? builtinVersion;
  }

  static Future<WebPanelVersionInfo> checkLatest() async {
    Future<WebPanelVersionInfo> doFetch() async {
      final http.Response response;
      try {
        response = await http.get(
          Uri.parse(
              'https://api.github.com/repos/Zephyruso/zashboard/releases/latest'),
          headers: {'Accept': 'application/vnd.github.v3+json'},
        ).timeout(const Duration(seconds: 15));
      } on TimeoutException {
        throw Exception(tr('请求超时，请检查网络连接后重试'));
      }

      if (response.statusCode == 403) {
        throw Exception(tr('GitHub API 请求频率超限，请稍后再试'));
      }
      if (response.statusCode != 200) {
        throw Exception(tr('GitHub API 请求失败 (${response.statusCode})'));
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final tag = data['tag_name'] as String;
      final assets = data['assets'] as List;

      final distAsset = assets.firstWhere(
        (a) => (a['name'] as String).toLowerCase() == 'dist.zip',
        orElse: () => throw Exception(tr('发布包中未找到 dist.zip')),
      );
      final downloadUrl = distAsset['browser_download_url'] as String;
      _validateGitHubReleaseDownloadUrl(downloadUrl);
      final digest = distAsset['digest'] as String?;
      final sha256Digest = _parseSha256Digest(digest);
      if (sha256Digest == null) {
        throw Exception(tr('发布包缺少 SHA256 摘要，已拒绝更新'));
      }

      return WebPanelVersionInfo(
        tag: tag,
        downloadUrl: downloadUrl,
        sha256: sha256Digest,
      );
    }

    try {
      return await doFetch();
    } on TimeoutException {
      await Future.delayed(const Duration(seconds: 2));
      return await doFetch();
    } on SocketException {
      await Future.delayed(const Duration(seconds: 2));
      return await doFetch();
    }
  }

  static bool _installing = false;
  static Future<void>? _cleanup;

  static Future<void> downloadAndInstall(
    WebPanelVersionInfo info,
    void Function(double progress) onProgress,
  ) async {
    while (_cleanup != null) {
      try {
        await _cleanup;
      } catch (_) {
        // Installation checks its own target paths independently.
      }
    }
    if (_installing) throw StateError('Panel installation is already running');
    _installing = true;
    try {
      await _install(info, onProgress);
    } finally {
      _installing = false;
    }
  }

  /// Hash and decompress off the UI isolate, reading compressed data from disk.
  static Future<void> _extractArchive(
      String path, String destination, String digest) async {
    if ((await sha256.bind(File(path).openRead()).first)
            .toString()
            .toLowerCase() !=
        digest.toLowerCase()) {
      throw const FormatException('面板发布包校验失败，请稍后重试');
    }
    final input = InputFileStream(path);
    try {
      final archive = ZipDecoder().decodeBuffer(input);
      final validated = validateArchive(archive, message: (value) => value);
      final staging = Directory(destination);
      if (staging.existsSync()) staging.deleteSync(recursive: true);
      staging.createSync(recursive: true);
      for (final entry in validated) {
        final target = '$destination/${entry.path}';
        if (entry.file.isFile) {
          final output = File(target)..createSync(recursive: true);
          final bytes = entry.file.content as List<int>;
          if (bytes.length != entry.file.size ||
              getCrc32(bytes) != entry.file.crc32) {
            throw const FormatException('面板发布包校验失败，请稍后重试');
          }
          output.writeAsBytesSync(bytes);
          entry.file.clear();
        } else {
          Directory(target).createSync(recursive: true);
        }
      }
      if (!File('$destination/index.html').existsSync()) {
        throw const FormatException('解压后未找到 index.html，发布包格式有误');
      }
    } finally {
      input.closeSync();
    }
  }

  static final _versionDirectory = RegExp(r'^[vV]?\d+(?:\.\d+)+$');
  static final _serving = <String, int>{};

  static String _key(String path) =>
      Platform.isWindows ? path.toLowerCase() : path;

  static Future<void> cleanupTemporaryFiles() {
    if (_installing) {
      PartialCleanup.skipped();
      return Future.value();
    }
    return _cleanup ??= _sweep().whenComplete(() => _cleanup = null);
  }

  static Future<void> _sweep() async {
    var failed = false;
    await for (final entry in _temporaryFiles()) {
      try {
        final type =
            await FileSystemEntity.type(entry.path, followLinks: false);
        if (entry is File && type == FileSystemEntityType.file) {
          await entry.delete();
        } else if (entry is Directory &&
            type == FileSystemEntityType.directory) {
          final key = _key(await entry.resolveSymbolicLinks());
          if (!_serving.containsKey(key)) await entry.delete(recursive: true);
        }
      } on FileSystemException {
        failed = true;
      }
    }
    if (failed) throw StateError('Some panel files could not be removed');
  }

  static Future<int> temporaryFilesSize() async {
    var bytes = 0;
    await for (final entry in _temporaryFiles()) {
      if (entry is File) {
        bytes += await entry.length();
      } else if (entry is Directory) {
        await for (final file
            in entry.list(recursive: true, followLinks: false)) {
          if (file is File) bytes += await file.length();
        }
      }
    }
    return _installing ? 0 : bytes;
  }

  static Stream<FileSystemEntity> _temporaryFiles() async* {
    if (_installing) return;
    final appDir = await getApplicationSupportDirectory();
    final base = Directory('${appDir.path}/zashboard');
    final rootType = await FileSystemEntity.type(base.path, followLinks: false);
    if (rootType == FileSystemEntityType.notFound) return;
    if (rootType != FileSystemEntityType.directory) {
      throw StateError('The panel directory is unavailable');
    }
    final root = _key(await base.resolveSymbolicLinks());
    final prefs = await SharedPreferences.getInstance();
    final active = prefs.getString(_prefPath);
    final protected = <String>{};
    if (active != null) {
      protected.add(
          _key(Directory(active).absolute.uri.normalizePath().toFilePath()));
      if (await Directory(active).exists()) {
        protected.add(_key(await Directory(active).resolveSymbolicLinks()));
      }
    }
    await for (final entry in base.list(followLinks: false)) {
      if (_installing) return;
      final name = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      if (entry is File && name == 'download.zip') {
        yield entry;
        continue;
      }
      if (entry is! Directory) continue;
      final version = name.replaceFirst(RegExp(r'\.(staging|backup)$'), '');
      if (!_versionDirectory.hasMatch(version)) continue;
      final path = _key(await entry.resolveSymbolicLinks());
      if (!path.startsWith('$root${Platform.pathSeparator}')) continue;
      if (_serving.containsKey(path) ||
          protected.any((p) =>
              p == path || p.startsWith('$path${Platform.pathSeparator}'))) {
        continue;
      }
      // Keep the only recovery copy after an interrupted directory swap.
      final target = Directory.fromUri(base.uri.resolve(version));
      if (name.endsWith('.backup') &&
          protected.contains(_key(target.absolute.path)) &&
          !await target.exists()) {
        continue;
      }
      yield entry;
    }
  }

  static Future<void> _install(
    WebPanelVersionInfo info,
    void Function(double progress) onProgress,
  ) async {
    if (!_versionDirectory.hasMatch(info.tag) ||
        NumericVersion.tryParse(info.tag) == null) {
      throw FormatException(tr('版本格式异常'));
    }
    final appDir = await getApplicationSupportDirectory();
    final baseDir = Directory('${appDir.path}/zashboard');
    await baseDir.create(recursive: true);
    if (await FileSystemEntity.type(baseDir.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw StateError('Unsafe panel directory');
    }

    final zipFile = File('${baseDir.path}/download.zip');
    final newDir = Directory('${baseDir.path}/${info.tag}');
    final stagingDir = Directory('${newDir.path}.staging');
    final backupDir = Directory('${newDir.path}.backup');
    for (final entry in [zipFile, newDir, stagingDir, backupDir]) {
      if (await FileSystemEntity.isLink(entry.path)) {
        throw StateError('Unsafe panel path');
      }
    }
    var switched = false;
    var backedUpExisting = false;

    try {
      await _downloadArchive(info, zipFile, onProgress);
      onProgress(0.80);

      final archivePath = zipFile.path;
      final destination = stagingDir.path;
      final expectedDigest = info.sha256;
      try {
        await Isolate.run(
            () => _extractArchive(archivePath, destination, expectedDigest));
      } on FormatException catch (error) {
        throw FormatException(tr(error.message));
      }
      onProgress(0.95);

      if (backupDir.existsSync()) await backupDir.delete(recursive: true);
      if (newDir.existsSync()) {
        await newDir.rename(backupDir.path);
        backedUpExisting = true;
      }
      try {
        await stagingDir.rename(newDir.path);
        switched = true;
      } catch (_) {
        if (backedUpExisting && !newDir.existsSync()) {
          await backupDir.rename(newDir.path);
          backedUpExisting = false;
        }
        rethrow;
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefVersion, info.tag);
      await prefs.setString(_prefPath, newDir.path);

      if (backupDir.existsSync()) await backupDir.delete(recursive: true);
      backedUpExisting = false;
      switched = false;
      onProgress(1.0);
    } catch (_) {
      // Clean up staging files if download or extraction fails.
      if (zipFile.existsSync()) await zipFile.delete();
      if (stagingDir.existsSync()) await stagingDir.delete(recursive: true);
      if (switched) {
        if (newDir.existsSync()) await newDir.delete(recursive: true);
        if (backedUpExisting && backupDir.existsSync()) {
          await backupDir.rename(newDir.path);
        }
      }
      rethrow;
    } finally {
      if (zipFile.existsSync()) await zipFile.delete();
    }
  }

  static String? _parseSha256Digest(String? digest) {
    if (digest == null || digest.trim().isEmpty) return null;
    final value = digest.trim().toLowerCase();
    final match = RegExp(r'^(?:sha256:)?([a-f0-9]{64})$').firstMatch(value);
    return match?.group(1);
  }

  static void _validateGitHubReleaseDownloadUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'github.com' ||
        uri.pathSegments.length < 5 ||
        uri.pathSegments[2] != 'releases' ||
        uri.pathSegments[3] != 'download') {
      throw Exception(tr('发布包下载地址不可信，已拒绝更新'));
    }
  }
}

/// Synchronizes Web panel state between the tab WebViews and pushed console.
class WebPanelSync {
  WebPanelSync._();
  static final instance = WebPanelSync._();

  Future<void> Function()? _save;
  Future<void> Function()? _reload;
  Future<void> Function()? _syncAppearance;
  Future<void> Function()? _reloadConnections;
  Future<void> Function()? _syncConnectionsAppearance;
  Object? _proxyOwner;
  Object? _connectionsOwner;
  final Map<Object, Future<void> Function()> _webViewReloaders = {};
  final Map<Object, Future<void> Function()> _webViewRestarters = {};

  /// Whether the connections tab is currently visible in WebView mode.
  bool connectionsTabActive = false;

  /// Whether the proxy tab is currently active.
  /// MainShell updates this flag to gate ProxyPage lifecycle reloads.
  bool proxyTabActive = false;

  void register({
    Object? owner,
    required Future<void> Function() save,
    required Future<void> Function() reload,
    Future<void> Function()? syncAppearance,
  }) {
    _proxyOwner = owner;
    _save = save;
    _reload = reload;
    _syncAppearance = syncAppearance;
  }

  void unregister({Object? owner}) {
    if (owner != null && !identical(owner, _proxyOwner)) return;
    _proxyOwner = null;
    _save = null;
    _reload = null;
    _syncAppearance = null;
  }

  void registerConnections({
    Object? owner,
    required Future<void> Function() reload,
    Future<void> Function()? syncAppearance,
  }) {
    _connectionsOwner = owner;
    _reloadConnections = reload;
    _syncConnectionsAppearance = syncAppearance;
  }

  void unregisterConnections({Object? owner}) {
    if (owner != null && !identical(owner, _connectionsOwner)) return;
    _connectionsOwner = null;
    _reloadConnections = null;
    _syncConnectionsAppearance = null;
  }

  void registerWebView(
    Object owner,
    Future<void> Function() reload, {
    Future<void> Function()? restartServer,
  }) {
    _webViewReloaders[owner] = reload;
    if (restartServer != null) _webViewRestarters[owner] = restartServer;
  }

  void unregisterWebView(Object owner) {
    _webViewReloaders.remove(owner);
    _webViewRestarters.remove(owner);
  }

  /// Reopens each local server against the newly installed resource directory.
  Future<WebPanelReloadResult> restartAllWebViews({
    Duration timeout = const Duration(seconds: 45),
  }) async {
    final callbacks =
        Map<Object, Future<void> Function()>.from(_webViewRestarters);
    final results = <Object, bool>{};
    for (final entry in callbacks.entries) {
      try {
        await entry.value().timeout(timeout);
        results[entry.key] = true;
      } catch (_) {
        results[entry.key] = false;
      }
    }
    return WebPanelReloadResult(
      total: callbacks.length,
      failed: results.values.where((succeeded) => !succeeded).length,
      results: Map.unmodifiable(results),
    );
  }

  Future<WebPanelReloadResult> reloadAllWebViews() async {
    final callbacks = List<Future<void> Function()>.from(
      _webViewReloaders.values,
    );
    var failed = 0;
    await Future.wait(callbacks.map((callback) async {
      try {
        await callback();
      } catch (_) {
        failed++;
      }
    }));
    return WebPanelReloadResult(total: callbacks.length, failed: failed);
  }

  Future<void> save() async => _save?.call();
  Future<void> reload() async => _reload?.call();

  Future<void> syncAppearance() async {
    final tasks = <Future<void>>[];
    final proxy = _syncAppearance;
    final connections = _syncConnectionsAppearance;
    if (proxy != null) tasks.add(_runSafely(proxy));
    if (connections != null) tasks.add(_runSafely(connections));
    if (tasks.isEmpty) return;
    await Future.wait(tasks);
  }

  Future<void> _runSafely(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {}
  }

  Future<void> reloadConnections({bool force = false}) async {
    if (!force && !connectionsTabActive) return;
    return _reloadConnections?.call();
  }
}

class WebPanelReloadResult {
  const WebPanelReloadResult({
    required this.total,
    required this.failed,
    this.results = const {},
  });

  final int total;
  final int failed;
  final Map<Object, bool> results;

  bool get succeeded => failed == 0;
}
