import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/files/transfer_cache.dart';
import '../../services/zashboard_config_validator.dart';
import 'group_icons.dart';

typedef GroupIconImport = ({Map<String, String> icons, int skipped});

abstract final class GroupIconFiles {
  static Future<String?> pickImage() => TransferCache.pick(
        () => FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp', 'gif', 'svg'],
          withReadStream: true,
        ),
        _readIconFile,
      );

  static Future<GroupIconImport?> pickZashboard() async {
    final bytes = await ZashboardConfigValidator.pickFile(const ['json', 'js']);
    return bytes == null ? null : decodeZashboard(bytes);
  }

  /// Zashboard configuration is JSON even with the .js extension.
  static Future<GroupIconImport> decodeZashboard(Uint8List bytes) async {
    if (bytes.length > ZashboardConfigValidator.maxBytes) {
      throw const FormatException('Panel settings exceed the size limit');
    }
    var root = jsonDecode(utf8.decode(bytes));
    if (root is String) root = jsonDecode(root);
    if (root is! Map) throw const FormatException('Invalid panel settings');
    final column = root[GroupIcons.key];
    final entries = column is String ? jsonDecode(column) : column;
    if (entries == null) return (icons: const <String, String>{}, skipped: 0);
    if (entries is! List || entries.length > ZashboardConfigValidator.maxKeys) {
      throw const FormatException('Invalid group icon settings');
    }

    final icons = <String, String>{};
    var skipped = 0;
    for (final entry in entries) {
      if (entry case {'name': final String name, 'icon': final String icon}
          when name.trim().isNotEmpty &&
              !name.contains(RegExp(r'[\x00-\x1f]'))) {
        try {
          icons[name] = await _importedIcon(icon.trim());
          continue;
        } catch (_) {
          // Continue with the other mappings when one image is invalid.
        }
      }
      skipped++;
    }
    return (icons: icons, skipped: skipped);
  }

  static Future<String> _importedIcon(String icon) async {
    if (GroupIcons.isImageUrl(icon)) return icon;
    if (icon.length > _fileLimit * 3 + 64) {
      throw const FormatException('Inline icon exceeds the size limit');
    }
    const rawSvg = 'data:image/svg+xml,';
    if (icon.startsWith(rawSvg)) {
      final raw = icon.substring(rawSvg.length);
      final source =
          raw.trimLeft().startsWith('<') ? raw : Uri.decodeComponent(raw);
      return _encodeIcon(utf8.encode(source), isSvg: true);
    }
    final data = UriData.parse(icon);
    const supported = {
      'image/png',
      'image/jpeg',
      'image/webp',
      'image/gif',
      'image/svg+xml',
    };
    if (!supported.contains(data.mimeType)) {
      throw const FormatException('Unsupported group icon');
    }
    return _encodeIcon(data.contentAsBytes(),
        isSvg: data.mimeType == 'image/svg+xml');
  }
}

const _fileLimit = 512 * 1024;

Future<String> _readIconFile(PlatformFile file) async {
  if (file.size > _fileLimit) {
    throw const FormatException('Icon file too large');
  }
  final dataInMemory = file.bytes;
  final path = file.path;
  final stream = file.readStream ??
      (dataInMemory != null
          ? Stream.value(dataInMemory)
          : path == null
              ? null
              : File(path).openRead());
  if (stream == null) throw const FormatException('Icon file unavailable');
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (bytes.length + chunk.length > _fileLimit) {
      throw const FormatException('Icon file too large');
    }
    bytes.add(chunk);
  }
  final data = bytes.takeBytes();
  return _encodeIcon(data, isSvg: file.extension?.toLowerCase() == 'svg');
}

Future<String> _encodeIcon(Uint8List data, {required bool isSvg}) async {
  if (data.isEmpty || data.length > _fileLimit) {
    throw const FormatException('Invalid icon size');
  }
  if (isSvg) {
    await _validateSvg(data);
    // Zashboard displays base64 SVG through its image path. Its raw SVG prefix
    // takes a different path that inserts markup into the document.
    return 'data:image/svg+xml;base64,${base64Encode(data)}';
  }

  final mime = _rasterMime(data);
  final buffer = await ui.ImmutableBuffer.fromUint8List(data);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      if (descriptor.width > 4096 || descriptor.height > 4096) {
        throw const FormatException('Icon dimensions too large');
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
  return 'data:$mime;base64,${base64Encode(data)}';
}

String _rasterMime(Uint8List data) {
  bool matches(List<int> signature, {int offset = 0}) =>
      data.length >= offset + signature.length &&
      signature.indexed.every((entry) => data[offset + entry.$1] == entry.$2);
  if (matches(const [137, 80, 78, 71, 13, 10, 26, 10])) return 'image/png';
  if (matches(const [255, 216, 255])) return 'image/jpeg';
  if (matches('GIF87a'.codeUnits) || matches('GIF89a'.codeUnits)) {
    return 'image/gif';
  }
  if (matches('RIFF'.codeUnits) && matches('WEBP'.codeUnits, offset: 8)) {
    return 'image/webp';
  }
  throw const FormatException('Unsupported raster format');
}

Future<void> _validateSvg(Uint8List data) async {
  final source = utf8.decode(data);
  if (RegExp(r'<!\s*(?:DOCTYPE|ENTITY)', caseSensitive: false)
      .hasMatch(source)) {
    throw const FormatException('Unsupported SVG declaration');
  }
  final svg = await vg.loadPicture(SvgStringLoader(source), null);
  try {
    final size = svg.size;
    if (!size.isFinite || size.isEmpty) {
      throw const FormatException('Invalid SVG dimensions');
    }
  } finally {
    svg.picture.dispose();
  }
}
