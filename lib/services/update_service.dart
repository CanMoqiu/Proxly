import '../core/files/cache_guard.dart';
import '../l10n/app_locale.dart';
// lib/services/update_service.dart
import 'dart:io';
import 'dart:ffi' show Abi;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:open_file/open_file.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'github_download_accelerator.dart';
import 'app_platform.dart';
import 'app_version.dart';
import 'version_comparator.dart';

enum UpdateChannel {
  stable('正式版'),
  beta('测试版');

  const UpdateChannel(this.label);
  final String label;
}

class UpdateInfo {
  final String tag;
  final String apkUrl;
  final String ipaUrl;
  final String? sha256;
  final String? body;

  const UpdateInfo({
    required this.tag,
    this.apkUrl = '',
    this.ipaUrl = '',
    this.sha256,
    this.body,
  });
}

enum _UpdatePackage { apk, ipa }

class UpdateDownloadSizeGuard {
  final int maxBytes;
  int receivedBytes = 0;

  UpdateDownloadSizeGuard({required this.maxBytes});

  void validateContentLength(int? contentLength) {
    if (contentLength != null && contentLength > maxBytes) {
      throw Exception(tr('安装包超过 250 MB 限制'));
    }
  }

  void addChunk(int length) {
    receivedBytes += length;
    if (receivedBytes > maxBytes) {
      throw Exception(tr('安装包超过 250 MB 限制'));
    }
  }
}

class UpdateService {
  UpdateService._()
      : _temporaryDirectory = getTemporaryDirectory,
        _documentsDirectory = getApplicationDocumentsDirectory,
        _now = DateTime.now;
  @visibleForTesting
  UpdateService.forTesting({
    required Future<Directory> Function() temporaryDirectory,
    Future<Directory> Function() documentsDirectory =
        getApplicationDocumentsDirectory,
    DateTime Function()? now,
  })  : _temporaryDirectory = temporaryDirectory,
        _documentsDirectory = documentsDirectory,
        _now = now ?? DateTime.now;
  static final instance = UpdateService._();

  static const _maxPackageBytes = 250 * 1024 * 1024;
  static const _iosDownloadsFolder = 'Downloads';

  static const _repo = 'CanMoqiu/proxly';
  static const _prefKey = 'last_update_check';
  static const _failedCheckKey = 'last_failed_update_check';
  static const _successInterval = Duration(hours: 24);
  static const _failureInterval = Duration(minutes: 5);
  static const _autoCheckKey = 'automatic_update_check_enabled';
  static const _skipKey = 'skipped_update_version';
  static const _cachedAssetKey = 'cached_apk_url';
  static const _cachedTagKey = 'cached_apk_tag';
  static final _placeholderTag = RegExp(r'^untagged-[0-9a-f]+$');
  static final _releaseTitle = RegExp(
    r'^Proxly (\d{2}\.\d+(?:\.\d+)?)(?:（测试版）| \(Test version\))?$',
  );
  static final _ipaFileName = RegExp(r'^Proxly-iOS-\d+\.\d+(?:\.\d+)?\.ipa$');
  static const _ipaStagingPrefix = 'proxly-ipa-';
  final Set<String> _activeIpaStages = {};
  Future<void>? _ipaTemporaryCleanup;

  Future<void> cleanupIpaTemporaryFiles() =>
      _ipaTemporaryCleanup ??= _cleanupIpaTemporaryFiles()
          .whenComplete(() => _ipaTemporaryCleanup = null);

  Future<int> abandonedIpaBytes() async {
    var bytes = 0;
    await for (final (_, file) in _abandonedIpaStages()) {
      if (file != null) bytes += await file.length();
    }
    return bytes;
  }

  Future<void> _cleanupIpaTemporaryFiles() async {
    var failed = false;
    if (_activeIpaStages.isNotEmpty) PartialCleanup.skipped();
    await for (final (stage, file) in _abandonedIpaStages()) {
      try {
        if (_activeIpaStages.contains(stage.path) ||
            await FileSystemEntity.type(stage.path, followLinks: false) !=
                FileSystemEntityType.directory) {
          continue;
        }
        if (file != null &&
            await FileSystemEntity.type(file.path, followLinks: false) ==
                FileSystemEntityType.file) {
          await file.delete();
        }
        // Never recursively remove unrelated data.
        await stage.delete();
      } on FileSystemException {
        failed = true;
      }
    }
    if (failed) throw StateError('Some IPA stages could not be removed');
  }

  Stream<(Directory, File?)> _abandonedIpaStages() async* {
    if (!AppPlatform.isIOS) return;
    final temp = await _temporaryDirectory();
    await for (final entry in temp.list(followLinks: false)) {
      if (entry is! Directory ||
          !entry.uri.pathSegments
              .where((part) => part.isNotEmpty)
              .last
              .startsWith(_ipaStagingPrefix) ||
          _activeIpaStages.contains(entry.path)) {
        continue;
      }
      final contents = await entry.list(followLinks: false).take(2).toList();
      if (contents.isEmpty) {
        yield (entry, null);
      } else if (contents case [final File file]
          when _ipaFileName.hasMatch(file.uri.pathSegments.last)) {
        yield (entry, file);
      }
    }
  }

  /// Measure the instant size without replacing a retryable installer.
  Future<int> cachedApkBytes() async {
    if (!AppPlatform.isAndroid || _apkFiles.busy || _installerOpen) return 0;
    final directory = await _temporaryDirectory();
    final apk = File('${directory.path}/proxly_update.apk');
    final type = await FileSystemEntity.type(apk.path, followLinks: false);
    return switch (type) {
      FileSystemEntityType.notFound => 0,
      FileSystemEntityType.file => apk.length(),
      _ => throw StateError('The cached Android installer is unavailable'),
    };
  }

  final ValueNotifier<UpdateInfo?> availableUpdate = ValueNotifier(null);
  final Future<Directory> Function() _temporaryDirectory;
  final Future<Directory> Function() _documentsDirectory;
  final DateTime Function() _now;
  final _apkFiles = CacheGuard();
  bool _installerOpen = false;

  void installerReturned() => _installerOpen = false;
  Future<UpdateInfo?>? _updateCheck;
  int _generation = 0;
  static const _channelKey = 'update_channel';

  Future<UpdateChannel> channel() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_channelKey);
    for (final value in UpdateChannel.values) {
      if (saved == value.name) return value;
    }
    return UpdateChannel.stable;
  }

  Future<void> setChannel(UpdateChannel value) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      if (!await prefs.setString(_channelKey, value.name)) {
        throw StateError('Could not save update channel');
      }
    } catch (_) {
      await prefs.reload();
      rethrow;
    }
    invalidateUpdateCheck();
  }

  void invalidateUpdateCheck() {
    _generation++;
    _updateCheck = null;
    availableUpdate.value = null;
  }

  /// Remove only our obsolete installer, never a newer APK awaiting installation.
  Future<void> cleanupInstalledApk() async {
    if (!AppPlatform.isAndroid) return;
    if (_installerOpen) {
      PartialCleanup.skipped();
      return;
    }
    try {
      await _apkFiles.clear(() async {
        final prefs = await SharedPreferences.getInstance()
            .timeout(const Duration(seconds: 1));
        final tag = prefs.getString(_cachedTagKey);
        if (tag != null) {
          final installed = await PackageInfo.fromPlatform()
              .timeout(const Duration(seconds: 1));
          final comparison = compareNumericVersions(tag, installed.version);
          if (comparison == null || comparison > 0) return;
        }
        await _removeApk();
      });
    } catch (_) {
      // Retry on the next update attempt.
    }
  }

  Future<void> clearCachedApk() async {
    if (!AppPlatform.isAndroid) return;
    if (_installerOpen) {
      PartialCleanup.skipped();
      return;
    }
    await _apkFiles.clear(_removeApk);
  }

  Future<void> _removeApk() async {
    final directory =
        await _temporaryDirectory().timeout(const Duration(seconds: 2));
    final path = '${directory.path}/proxly_update.apk';
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.file) {
      await File(path).delete();
    } else if (type != FileSystemEntityType.notFound) {
      throw StateError('Unsafe installer path');
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cachedTagKey);
    await prefs.remove(_cachedAssetKey);
  }

  /// Automatic checks honor skipped versions and use separate success and
  /// retry intervals. Manual checks can find a skipped version again.
  Future<UpdateInfo?> checkForUpdate({required bool silent}) async {
    if (!AppPlatform.supportsUpdateChecks) return null;
    final generation = _generation;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (silent && !(prefs.getBool(_autoCheckKey) ?? true)) return null;
      final selected = await channel();
      if (generation != _generation) return null;
      final suffix = '_${selected.name}';
      if (silent &&
          (_updateCheck != null ||
              _checkedWithin(
                  prefs.getInt(_prefKey + suffix), _successInterval) ||
              _checkedWithin(
                  prefs.getInt(_failedCheckKey + suffix), _failureInterval))) {
        return null;
      }
      final pending = _updateCheck ??=
          _checkAndRecord(prefs, selected, generation).whenComplete(() {
        if (generation == _generation) _updateCheck = null;
      });
      final update = await pending;
      if (generation != _generation) return null;
      final skippedTag = silent ? prefs.getString(_skipKey + suffix) : null;
      if (update != null &&
          skippedTag != null &&
          compareNumericVersions(update.tag, skippedTag) == 0) {
        return null;
      }
      availableUpdate.value = update;
      return silent && !(prefs.getBool(_autoCheckKey) ?? true) ? null : update;
    } catch (_) {
      if (silent || generation != _generation) return null;
      rethrow;
    }
  }

  bool _checkedWithin(int? timestamp, Duration interval) {
    if (timestamp == null) return false;
    final elapsed = _now().millisecondsSinceEpoch - timestamp;
    return elapsed >= 0 && elapsed < interval.inMilliseconds;
  }

  Future<UpdateInfo?> _checkAndRecord(
      SharedPreferences prefs, UpdateChannel selected, int generation) async {
    final suffix = '_${selected.name}';
    try {
      final update = await _fetchUpdate(selected, generation);
      if (generation == _generation) {
        await prefs.setInt(_prefKey + suffix, _now().millisecondsSinceEpoch);
      }
      return update;
    } catch (_) {
      if (generation == _generation) {
        await prefs.setInt(
            _failedCheckKey + suffix, _now().millisecondsSinceEpoch);
      }
      rethrow;
    }
  }

  Future<UpdateInfo?> _fetchUpdate(
      UpdateChannel selected, int generation) async {
    final installed =
        NumericVersion.tryParse((await PackageInfo.fromPlatform()).version);
    if (installed == null) throw FormatException(tr('版本格式异常'));
    var highest = installed;
    UpdateInfo? best;
    // Follow pagination on the fixed API origin, never an arbitrary Link URL.
    for (var page = 1; generation == _generation; page++) {
      final res = await http.get(
        Uri.https('api.github.com', '/repos/$_repo/releases',
            {'per_page': '100', 'page': '$page'}),
        headers: {'Accept': 'application/vnd.github.v3+json'},
      ).timeout(const Duration(seconds: 10));
      if (res.statusCode == 403) throw Exception(tr('GitHub API 请求频率超限，请稍后再试'));
      if (res.statusCode != HttpStatus.ok) {
        throw Exception(tr('GitHub API 请求失败 (${res.statusCode})'));
      }
      final releases = jsonDecode(utf8.decode(res.bodyBytes));
      if (releases is! List) throw FormatException(tr('GitHub API 返回格式异常'));
      for (final release in releases.whereType<Map<String, dynamic>>()) {
        if (release['draft'] == true) continue;
        final raw = release['tag_name'];
        if (raw is! String) continue;
        final placeholder = _placeholderTag.hasMatch(raw.trim());
        final tag =
            placeholder ? _tagFromReleaseTitle(release['name']) : raw.trim();
        if (tag == null) continue;
        final version = NumericVersion.tryParse(tag);
        if (version == null ||
            version.parts.length < 2 ||
            version.parts.length > 3 ||
            version.compareTo(highest) <= 0 ||
            (selected == UpdateChannel.stable &&
                (isTestAppVersion(tag) || release['prerelease'] == true))) {
          continue;
        }
        final info = _platformUpdate(release, tag, placeholder);
        if (info == null) continue;
        best = info;
        highest = version;
      }
      if (releases.isEmpty ||
          !(res.headers['link'] ?? '').contains('rel="next"')) {
        break;
      }
    }
    if (best != null && best.sha256 == null) {
      throw FormatException(tr('更新包缺少有效的校验信息'));
    }
    return best;
  }

  UpdateInfo? _platformUpdate(
      Map<String, dynamic> release, String tag, bool placeholder) {
    final assets = release['assets'];
    if (assets is! List) return null;
    final ios = AppPlatform.isIOS;
    final extension = ios ? '.ipa' : '.apk';
    final platform = ios ? 'iOS' : 'Android';
    final expected = 'Proxly-$platform-${displayAppVersion(tag)}$extension';
    final abi = switch (Abi.current()) {
      Abi.androidArm64 => 'arm64-v8a',
      Abi.androidX64 => 'x86_64',
      _ => null,
    };
    final candidates = <String, UpdateInfo>{};
    for (final asset in assets.whereType<Map<String, dynamic>>()) {
      final name = asset['name'];
      final rawUrl = asset['browser_download_url'];
      if (name is! String ||
          rawUrl is! String ||
          !name.endsWith(extension) ||
          (ios && name != expected)) {
        continue;
      }
      final url = rawUrl.trim();
      final uri = Uri.tryParse(url);
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host != 'github.com' ||
          !uri.path
              .toLowerCase()
              .startsWith('/${_repo.toLowerCase()}/releases/download/')) {
        continue;
      }
      final info = UpdateInfo(
        tag: tag,
        apkUrl: ios ? '' : url,
        ipaUrl: ios ? url : '',
        sha256: _parseSha256Digest(
            asset['digest'] is String ? asset['digest'] as String : null),
        body: release['body'] is String ? release['body'] as String : null,
      );
      if (candidates.containsKey(name)) return null;
      candidates[name] = info;
    }
    if (ios) return candidates[expected];
    return selectAndroidAsset(candidates, displayAppVersion(tag), abi,
        placeholder: placeholder);
  }

  @visibleForTesting
  static UpdateInfo? selectAndroidAsset(
      Map<String, UpdateInfo> assets, String version, String? abi,
      {bool placeholder = false}) {
    final base = 'Proxly-Android-$version';
    final universal = assets['$base.apk'];
    if (abi == 'arm64-v8a' || abi == 'x86_64') {
      final split = assets['Proxly-Android-$abi-$version.apk'];
      if (split != null &&
          (universal == null || _parseSha256Digest(split.sha256) != null)) {
        return split;
      }
    }
    if (universal != null || placeholder || assets.length != 1) {
      return universal;
    }
    return assets['app.apk'] ?? assets['Proxly-mobile-$version.apk'];
  }

  String? _tagFromReleaseTitle(Object? value) {
    if (value is! String) return null;
    final version = _releaseTitle.firstMatch(value.trim())?.group(1);
    if (version == null) return null;
    return version.split('.').length == 2 ? 'v$version.0' : 'v$version';
  }

  Future<bool> isAutomaticCheckEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_autoCheckKey) ?? true;
  }

  Future<void> setAutomaticCheckEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      if (!await prefs.setBool(_autoCheckKey, enabled)) {
        throw StateError('Could not save automatic update preference');
      }
    } catch (_) {
      await prefs.reload();
      rethrow;
    }
  }

  static String? _parseSha256Digest(String? digest) {
    if (digest == null) return null;
    final normalized = digest.trim().toLowerCase();
    final match =
        RegExp(r'^(?:sha256:)?([0-9a-f]{64})$').firstMatch(normalized);
    return match?.group(1);
  }

  /// Dismiss this version and suppress subsequent automatic reminders for it.
  Future<void> skipVersion(String tag) async {
    final prefs = await SharedPreferences.getInstance();
    final selected = await channel();
    if (!await prefs.setString('${_skipKey}_${selected.name}', tag)) {
      throw StateError('Could not save the skipped update version');
    }
    final available = availableUpdate.value;
    if (available != null && compareNumericVersions(available.tag, tag) == 0) {
      availableUpdate.value = null;
    }
  }

  Future<bool> _isLikelyPackage(File file, _UpdatePackage package) async {
    if (!await file.exists()) return false;
    final length = await file.length();
    final minimum = package == _UpdatePackage.apk ? 1024 * 1024 + 1 : 4;
    if (length < minimum || length > _maxPackageBytes) {
      return false;
    }
    final raf = await file.open();
    try {
      final header = await raf.read(4);
      return header.length == 4 &&
          header[0] == 0x50 &&
          header[1] == 0x4B &&
          ((header[2] == 0x03 && header[3] == 0x04) ||
              (package == _UpdatePackage.apk &&
                  ((header[2] == 0x05 && header[3] == 0x06) ||
                      (header[2] == 0x07 && header[3] == 0x08))));
    } finally {
      await raf.close();
    }
  }

  // Return a cached APK only when it still looks like an APK.
  Future<File?> _getCachedApk(
      String tag, String url, String? expectedSha256) async {
    final prefs = await SharedPreferences.getInstance();
    final tempDir = await _temporaryDirectory();
    final file = File('${tempDir.path}/proxly_update.apk');
    if (await FileSystemEntity.isLink(file.path)) {
      throw StateError('Unsafe installer path');
    }
    if (prefs.getString(_cachedTagKey) != tag ||
        prefs.getString(_cachedAssetKey) != url) {
      if (await file.exists()) await file.delete();
      return null;
    }
    if (await _isLikelyPackage(file, _UpdatePackage.apk) &&
        await _matchesExpectedSha256(file, expectedSha256)) {
      return file;
    }
    if (await file.exists()) await file.delete();
    return null;
  }

  Future<String> _fileSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  Future<bool> _matchesExpectedSha256(
    File file,
    String? expectedSha256,
  ) async {
    if (expectedSha256 == null) return false;
    final actual = await _fileSha256(file);
    return actual.toLowerCase() == expectedSha256.toLowerCase();
  }

  /// Stream an APK, reusing a valid cache. [onProgress] reports 0.0 to 1.0,
  /// or -1 for unknown size. [cancelled] aborts with cleanup and an exception.
  Future<File> downloadApk(
    String url,
    String tag,
    String? expectedSha256,
    void Function(double) onProgress,
    ValueNotifier<bool> cancelled,
  ) async {
    if (!AppPlatform.supportsApkUpdates) {
      throw UnsupportedError('APK updates are only available on Android');
    }
    expectedSha256 = _parseSha256Digest(expectedSha256);
    if (expectedSha256 == null) {
      throw FormatException(tr('更新包缺少有效的校验信息'));
    }
    if (_apkFiles.busy || _installerOpen) throw StateError('Installer in use');
    await cleanupInstalledApk();
    if (_apkFiles.busy || _installerOpen) throw StateError('Installer in use');
    return _apkFiles.use(() async {
      if (cancelled.value) throw const _CancelException();
      final cached = await _getCachedApk(tag, url, expectedSha256);
      if (cancelled.value) throw const _CancelException();
      if (cached != null) {
        onProgress(1.0);
        return cached;
      }

      final tempDir = await _temporaryDirectory();
      final file = File('${tempDir.path}/proxly_update.apk');
      await _downloadPackage(
        url,
        file,
        _UpdatePackage.apk,
        expectedSha256,
        onProgress,
        cancelled,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cachedAssetKey, url);
      await prefs.setString(_cachedTagKey, tag);
      return file;
    });
  }

  /// Save a checked IPA to the app's Downloads folder in iOS Files.
  Future<File> downloadIpa(
    String url,
    String tag,
    String? expectedSha256,
    void Function(double) onProgress,
    ValueNotifier<bool> cancelled,
  ) async {
    if (!AppPlatform.isIOS) {
      throw UnsupportedError('IPA updates are only available on iOS');
    }
    if (cancelled.value) throw const _CancelException();
    expectedSha256 = _parseSha256Digest(expectedSha256);
    if (expectedSha256 == null) {
      throw FormatException(tr('更新包缺少有效的校验信息'));
    }
    if (NumericVersion.tryParse(tag) == null) {
      throw FormatException(tr('版本格式异常'));
    }

    final documents = await _documentsDirectory();
    final downloads = Directory('${documents.path}/$_iosDownloadsFolder');
    final fileName = 'Proxly-iOS-${displayAppVersion(tag)}.ipa';
    final file = File('${downloads.path}/$fileName');
    if (await _isLikelyPackage(file, _UpdatePackage.ipa) &&
        await _matchesExpectedSha256(file, expectedSha256)) {
      if (cancelled.value) throw const _CancelException();
      onProgress(1);
      return file;
    }

    // Keep partial files outside the Documents directory exposed in Files.
    final tempDir = await _temporaryDirectory();
    final staging = tempDir.createTempSync(_ipaStagingPrefix);
    _activeIpaStages.add(staging.path);
    final stagedFile = File('${staging.path}/$fileName');
    try {
      await _downloadPackage(
        url,
        stagedFile,
        _UpdatePackage.ipa,
        expectedSha256,
        onProgress,
        cancelled,
      );
      if (cancelled.value) throw const _CancelException();
      await downloads.create(recursive: true);
      if (cancelled.value) throw const _CancelException();
      return await stagedFile.rename(file.path);
    } finally {
      try {
        if (await stagedFile.exists()) await stagedFile.delete();
        await staging.delete();
      } finally {
        _activeIpaStages.remove(staging.path);
      }
    }
  }

  Future<void> _downloadPackage(
    String url,
    File file,
    _UpdatePackage package,
    String? expectedSha256,
    void Function(double) onProgress,
    ValueNotifier<bool> cancelled,
  ) async {
    Object? lastError;
    for (final candidateUrl in GitHubDownloadAccelerator.candidates(
      url,
      includeMirrors: expectedSha256 != null,
    )) {
      if (cancelled.value) throw const _CancelException();
      try {
        await _downloadFromUrl(
          candidateUrl,
          file,
          package,
          expectedSha256,
          onProgress,
          cancelled,
        );
        return;
      } catch (e) {
        if (e is _CancelException) rethrow;
        lastError = e;
        onProgress(0);
      }
    }

    throw Exception(tr('下载失败: $lastError'));
  }

  Future<void> _downloadFromUrl(
    String url,
    File file,
    _UpdatePackage package,
    String? expectedSha256,
    void Function(double) onProgress,
    ValueNotifier<bool> cancelled,
  ) async {
    final httpClient = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    // Abort stalled headers or bodies without waiting for another data chunk.
    void cancelDownload() {
      if (cancelled.value) httpClient.close(force: true);
    }

    cancelled.addListener(cancelDownload);
    try {
      if (cancelled.value) throw const _CancelException();
      final request = await httpClient
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 12));
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode != HttpStatus.ok) {
        throw Exception(tr('下载失败 HTTP ${response.statusCode}'));
      }
      final mime = response.headers.contentType?.mimeType.toLowerCase();
      if (mime != null &&
          mime !=
              (package == _UpdatePackage.apk
                  ? 'application/vnd.android.package-archive'
                  : 'application/x-itunes-ipa') &&
          mime != 'application/octet-stream' &&
          mime != 'binary/octet-stream' &&
          mime != 'application/zip' &&
          mime != 'application/x-zip-compressed') {
        throw Exception(tr('下载内容类型异常: $mime'));
      }
      final contentLength =
          response.contentLength > 0 ? response.contentLength : null;
      final sizeGuard = UpdateDownloadSizeGuard(maxBytes: _maxPackageBytes)
        ..validateContentLength(contentLength);
      final output = await file.open(mode: FileMode.write);
      try {
        await for (final chunk
            in response.timeout(const Duration(seconds: 30))) {
          if (cancelled.value) throw const _CancelException();
          sizeGuard.addChunk(chunk.length);
          // Await disk writes so a fast network cannot queue the entire package.
          await output.writeFrom(chunk);
          if (cancelled.value) throw const _CancelException();
          if (contentLength != null && contentLength > 0) {
            onProgress(sizeGuard.receivedBytes / contentLength);
          } else {
            onProgress(-1);
          }
        }
      } finally {
        await output.close();
      }

      if (!await _isLikelyPackage(file, package)) {
        throw Exception(tr(
            package == _UpdatePackage.apk ? '下载内容不是有效 APK' : '下载内容不是有效 IPA'));
      }
      if (!await _matchesExpectedSha256(file, expectedSha256)) {
        throw Exception(tr('下载内容 SHA256 校验失败'));
      }
      if (cancelled.value) throw const _CancelException();
    } catch (_) {
      if (await file.exists()) await file.delete();
      if (cancelled.value) throw const _CancelException();
      rethrow;
    } finally {
      cancelled.removeListener(cancelDownload);
      httpClient.close(force: true);
    }
  }

  Future<void> installApk(File file) async {
    if (!AppPlatform.supportsApkUpdates) {
      throw UnsupportedError('APK installation is only available on Android');
    }
    await _apkFiles.use(() async {
      _installerOpen = true;
      try {
        final result = await OpenFile.open(file.path);
        if (result.type != ResultType.done) {
          throw Exception(tr('安装失败(${result.type.name}): ${result.message}'));
        }
      } catch (_) {
        _installerOpen = false;
        rethrow;
      }
    });
  }
}

class _CancelException implements Exception {
  const _CancelException();
}
