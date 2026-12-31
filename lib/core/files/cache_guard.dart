import 'dart:async';

/// Report skipped work only to the current manual sweep. Automatic and
/// standalone maintenance stay best-effort.
class PartialCleanup implements Exception {
  static final _key = Object();
  static void skipped() => (Zone.current[_key] as void Function()?)?.call();

  static Future<void> track(Future<void> Function() work) async {
    var partial = false;
    await runZoned(work, zoneValues: {
      _key: () {
        partial = true;
      }
    });
    if (partial) throw PartialCleanup();
  }
}

/// Writers wait for a short sweep. Maintenance skips files already in use.
class CacheGuard {
  int _users = 0;
  Future<void>? _sweep;

  bool get busy => _users > 0;

  Future<T> use<T>(Future<T> Function() action) async {
    while (_sweep != null) {
      try {
        await _sweep;
      } catch (_) {
        // A failed sweep must not block normal file operations.
      }
    }
    _users++;
    try {
      return await action();
    } finally {
      _users--;
    }
  }

  Future<void> clear(Future<void> Function() action) {
    if (busy) {
      PartialCleanup.skipped();
      return Future.value();
    }
    return _sweep ??=
        Future.microtask(action).whenComplete(() => _sweep = null);
  }
}
