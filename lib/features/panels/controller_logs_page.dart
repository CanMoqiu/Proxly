import 'panel_selector.dart';
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../l10n/app_locale.dart';
import '../../services/clash_service.dart';
import '../../services/connection_settings_store.dart';
import '../../theme/app_theme.dart';
import '../../widgets/adaptive_ui.dart';
import '../../widgets/app_buttons.dart';

class _Log {
  _Log(this.time, this.level, this.message);
  final DateTime time;
  final String level, message;
  late final String searchable = message.toLowerCase();
}

class ControllerLogsPage extends StatefulWidget {
  const ControllerLogsPage({super.key, this.openLogs});

  final Future<WebSocket> Function()? openLogs;

  @override
  State<ControllerLogsPage> createState() => _ControllerLogsPageState();
}

class _ControllerLogsPageState extends State<ControllerLogsPage>
    with WidgetsBindingObserver {
  final _store = ConnectionSettingsStore.instance;
  final _logs = ListQueue<_Log>();
  WebSocket? _socket;
  StreamSubscription<dynamic>? _subscription;
  Timer? _repaint;
  int _request = 0;
  late final int _deviceGeneration;
  bool _connecting = false;
  bool _disconnected = false;
  bool _paused = false;
  String _query = '';
  String _level = '';
  static const _levels = {
    'debug': '调试',
    'info': '信息',
    'warning': '警告',
    'error': '错误',
  };

  String _levelLabel(String level) => tr(_levels[level] ?? '未知级别');

  Color _levelColor(String level, ThemeData theme, AppPalette palette) {
    return switch (level) {
      'debug' => palette.textSecondary,
      'info' => theme.colorScheme.primary,
      'warning' => palette.warning,
      'error' => theme.colorScheme.error,
      _ => palette.textSecondary,
    };
  }

  @override
  void initState() {
    super.initState();
    _deviceGeneration = _store.deviceGeneration;
    _store.addListener(_checkDevice);
    WidgetsBinding.instance.addObserver(this);
    _connect();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_socket == null && !_connecting) _connect();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _stop();
    }
  }

  void _checkDevice() {
    if (_deviceGeneration == _store.deviceGeneration) return;
    _stop();
    setState(() {
      _logs.clear();
      _disconnected = true;
    });
  }

  void _stop() {
    _request++;
    _connecting = false;
    _repaint?.cancel();
    _repaint = null;
    unawaited(_subscription?.cancel());
    _subscription = null;
    unawaited(_socket?.close().then<void>((_) {}).catchError((Object _) {}));
    _socket = null;
  }

  Future<void> _connect() async {
    if (_deviceGeneration != _store.deviceGeneration) return;
    final request = ++_request;
    setState(() {
      _connecting = true;
      _disconnected = false;
    });
    try {
      final socket =
          await (widget.openLogs ?? ClashService.instance.openLogs)();
      if (!mounted || request != _request) {
        await socket.close();
        return;
      }
      _socket = socket;
      _subscription = socket.listen(
        _receive,
        onError: (Object _) => _connectionEnded(request),
        onDone: () => _connectionEnded(request),
      );
      setState(() => _connecting = false);
    } catch (_) {
      _connectionEnded(request);
    }
  }

  void _connectionEnded(int request) {
    if (!mounted || request != _request) return;
    _stop();
    setState(() => _disconnected = true);
  }

  void _receive(dynamic frame) {
    // Discard live frames while paused so resuming never replays a backlog.
    if (_paused || frame is! String || frame.length > 32768) return;
    try {
      if (jsonDecode(frame)
          case {'type': final String level, 'payload': final String message}) {
        final severity = switch (level.toLowerCase()) {
          'trace' => 'debug',
          'fatal' || 'panic' => 'error',
          final value => value,
        };
        if (!_levels.containsKey(severity)) return;
        final first = _logs.isEmpty;
        _logs.addFirst(_Log(DateTime.now(), severity, message));
        if (_logs.length > 500) _logs.removeLast();
        if (first) {
          setState(() {});
        } else {
          _repaint ??= Timer(const Duration(milliseconds: 100), () {
            _repaint = null;
            if (mounted) setState(() {});
          });
        }
      }
    } on FormatException {
      // Ignore invalid controller frames.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _store.removeListener(_checkDevice);
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _logs
        .where((log) =>
            (_level.isEmpty || log.level == _level) &&
            (_query.isEmpty || log.searchable.contains(_query)))
        .toList();
    final palette = AppPalette.of(context);
    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        scrolledUnderElevation: 0,
        title: Text(tr('控制器日志'), style: AppControlLayout.pageTitle),
        leading: AppIconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.maybePop(context),
        ),
        actions: [
          AppIconButton(
            tooltip: tr(_paused ? '继续接收日志' : '暂停接收日志'),
            icon:
                Icon(_paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
            onPressed: () => setState(() => _paused = !_paused),
          ),
          AppIconButton(
            tooltip: tr('清空当前日志'),
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: _logs.isEmpty ? null : () => setState(_logs.clear),
          ),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: AdaptiveContent(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                        child: PanelSearchField(
                      decoration: InputDecoration(
                        hintText: tr('搜索日志'),
                        prefixIcon: const Icon(Icons.search),
                      ),
                      onChanged: (value) =>
                          setState(() => _query = value.trim().toLowerCase()),
                    )),
                    const SizedBox(width: 8),
                    AppSelect<String>(
                      value: _level,
                      options: {
                        '': tr('全部级别'),
                        for (final level in _levels.keys)
                          level: _levelLabel(level),
                      },
                      tooltip: tr('日志级别'),
                      compact: true,
                      onChanged: (level) => setState(() => _level = level),
                    ),
                  ],
                ),
              ),
              if (_disconnected)
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(tr('日志连接已断开')),
                    if (_store.deviceGeneration == _deviceGeneration)
                      AppActionButton(
                          variant: AppButtonVariant.text,
                          onPressed: _connect,
                          child: Text(tr('重试'))),
                  ],
                ),
              Expanded(
                child: rows.isEmpty
                    ? Center(
                        child: _connecting
                            ? const CircularProgressIndicator()
                            : Text(tr(_paused
                                ? '已暂停接收日志'
                                : (_logs.isEmpty ? '暂无日志' : '没有匹配的日志'))))
                    : ListView.separated(
                        padding: AdaptiveScrollPadding.page(context, top: 4),
                        itemCount: rows.length,
                        separatorBuilder: (_, __) => Divider(
                          color: palette.border,
                          thickness: 1,
                          height: 1,
                          indent: 8,
                          endIndent: 8,
                        ),
                        itemBuilder: (context, index) {
                          final log = rows[index];
                          final color = _levelColor(
                              log.level, Theme.of(context), palette);
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 9),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: color.withValues(alpha: .12),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 7, vertical: 3),
                                        child: Text(_levelLabel(log.level),
                                            style: TextStyle(
                                              color: color,
                                              fontWeight: FontWeight.w700,
                                              fontSize: 11,
                                            )),
                                      ),
                                    ),
                                    Text(
                                        TimeOfDay.fromDateTime(log.time)
                                            .format(context),
                                        style: TextStyle(
                                            color: palette.textSecondary,
                                            fontSize: 12)),
                                  ],
                                ),
                                const SizedBox(height: 5),
                                SelectableText(log.message),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
