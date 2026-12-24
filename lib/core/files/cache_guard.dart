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
    if (busy) return Future.value();
    return _sweep ??=
        Future.microtask(action).whenComplete(() => _sweep = null);
  }
}
