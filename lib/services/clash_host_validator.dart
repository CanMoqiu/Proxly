import '../l10n/app_locale.dart';

class ClashHostValidator {
  ClashHostValidator._();

  static const defaultAddress = '192.168.1.1';
  static const defaultPort = 9090;

  static String? validationError(String raw) {
    if (raw.trim().toLowerCase().startsWith('https://')) {
      return tr('暂不支持 HTTPS，请确认控制器的局域网 HTTP 地址');
    }
    if (raw.trim().isEmpty) return tr('请填写 Clash 控制器地址');
    final endpoint = parseEndpoint(raw);
    if (endpoint == null) return tr('控制器地址或端口无效');
    final host = endpoint.hostname.toLowerCase();
    if (!_isLocalOrPrivateHost(host)) {
      return tr('Clash 地址仅支持本机、局域网或本地域名');
    }
    return null;
  }

  static String normalizeAddress(String raw) {
    final value = raw.trim();
    if (value.toLowerCase().startsWith('https://')) return value;
    return _authority(value);
  }

  // Parse the literal authority before Uri can discard an explicit :80.
  static String _authority(String raw) {
    final address =
        raw.trim().replaceFirst(RegExp(r'^http://', caseSensitive: false), '');
    return address.split(RegExp(r'[/?#]')).first;
  }

  static ClashControllerEndpoint? parseEndpoint(String raw,
      {int defaultPort = ClashHostValidator.defaultPort}) {
    final value = _authority(raw);
    if (value.isEmpty || RegExp(r'[\s@\\]').hasMatch(value)) return null;
    var host = value;
    String? explicit;
    if (value.startsWith('[')) {
      final end = value.indexOf(']');
      if (end < 2) return null;
      host = value.substring(1, end);
      if (!host.contains(':')) return null;
      final tail = value.substring(end + 1);
      if (tail.isNotEmpty) {
        if (!tail.startsWith(':')) return null;
        explicit = tail.substring(1);
      }
    } else if (value.contains(':') &&
        value.indexOf(':') == value.lastIndexOf(':')) {
      final split = value.indexOf(':');
      host = value.substring(0, split);
      explicit = value.substring(split + 1);
    }
    if (host.isEmpty || host.contains('[') || host.contains(']')) return null;
    if (host.contains(':')) {
      try {
        Uri.parseIPv6Address(host);
      } on FormatException {
        return null;
      }
    }
    if (explicit != null && !RegExp(r'^[0-9]+$').hasMatch(explicit)) {
      return null;
    }
    final port = explicit == null ? defaultPort : int.tryParse(explicit);
    if (port == null || port < 1 || port > 65535) return null;
    return ClashControllerEndpoint(hostname: host, port: port);
  }

  static ({String address, String? error}) connectionEndpoint(
      String address, String port,
      {required bool sshOnly, String? savedPort}) {
    final endpoint = fromFields(address, port);
    if (!sshOnly || endpoint.error == null) return endpoint;
    return fromFields(address, savedPort ?? '');
  }

  static ({String address, String? error}) fromFields(
      String rawAddress, String rawPort) {
    final error = validationError(rawAddress);
    if (error != null) return (address: '', error: error);
    final endpoint = parseEndpoint(rawAddress);
    if (endpoint == null) {
      return (address: '', error: tr('请先填写控制器地址'));
    }
    final portText = rawPort.trim();
    final port = portText.isEmpty
        ? endpoint.port
        : RegExp(r'^[0-9]+$').hasMatch(portText)
            ? int.tryParse(portText)
            : null;
    if (port == null || port < 1 || port > 65535) {
      return (address: '', error: tr('控制器端口必须为 1–65535 之间的整数'));
    }
    return (address: _formatHostPort(endpoint.hostname, port), error: null);
  }

  static String hostOnly(String raw) {
    return parseEndpoint(raw)?.hostname.toLowerCase() ?? '';
  }

  static String _formatHostPort(String host, int port) {
    if (host.contains(':') && !host.startsWith('[')) {
      return '[$host]:$port';
    }
    return '$host:$port';
  }

  static bool _isLocalOrPrivateHost(String host) {
    if (host == 'localhost' ||
        host.endsWith('.local') ||
        host.endsWith('.lan') ||
        !host.contains('.')) {
      return true;
    }
    if (host == '::1' ||
        host.startsWith('fe80:') ||
        host.startsWith('fc') ||
        host.startsWith('fd')) {
      return true;
    }

    final parts = host.split('.');
    if (parts.length != 4) return false;
    final octets = parts.map(int.tryParse).toList();
    if (octets.any((part) => part == null || part < 0 || part > 255)) {
      return false;
    }
    final first = octets[0]!;
    final second = octets[1]!;
    return first == 10 ||
        first == 127 ||
        first == 192 && second == 168 ||
        first == 169 && second == 254 ||
        first == 172 && second >= 16 && second <= 31;
  }
}

class ClashControllerEndpoint {
  final String hostname;
  final int port;

  const ClashControllerEndpoint({
    required this.hostname,
    required this.port,
  });

  String get portText => port.toString();
}
