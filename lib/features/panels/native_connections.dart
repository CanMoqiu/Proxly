import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../l10n/app_locale.dart';
import '../../services/clash_service.dart';
import '../../services/clash_data_hub.dart';
import '../../services/connection_settings_store.dart';
import '../../services/connection_panel_preferences.dart';
import '../../services/tablet_layout.dart';
import '../../utils/traffic_formatter.dart';
import '../../theme/app_theme.dart';
import '../../widgets/adaptive_ui.dart';
import '../../widgets/app_buttons.dart';
import '../../widgets/app_popup.dart';
import '../../widgets/app_feedback.dart';
import 'panel_selector.dart';
import 'group_icons.dart';

class NativeConnections extends StatefulWidget {
  const NativeConnections({super.key, required this.active, this.hub});
  final bool active;
  final ClashDataHub? hub;
  @override
  State<NativeConnections> createState() => _NativeConnectionsState();
}

typedef _Row = ({ConnectionEntry entry, double down, double up});

enum _Scope { active, closed, all }

enum _Order {
  host,
  type,
  rule,
  chains,
  time,
  downSpeed,
  upSpeed,
  download,
  upload,
  source,
  inboundUser
}

class _NativeConnectionsState extends State<NativeConnections> {
  Timer? timer;
  bool loading = false, failed = false, closing = false;
  List<_Row> rows = [];
  final _search = TextEditingController();
  final _closed = <String, _Row>{};
  _Scope _scope = _Scope.active;
  _Order _order = _Order.time;
  String? _source;
  bool _descending = true;
  bool _paused = false;
  bool _savingChain = false;
  int _deviceGeneration = ConnectionSettingsStore.instance.deviceGeneration;
  DateTime? last;
  ClashDataHub get hub => widget.hub ?? ClashDataHub.instance;

  Map<String, String>? _layout;
  List<List<String>> _lines = const [];
  final _searchIndex = Expando<String>();
  String _searchable(ConnectionEntry c) => _searchIndex[c] ??= [
        c.host,
        _sourceLabel(c),
        c.type,
        c.network,
        c.destinationIp,
        c.destinationPort,
        c.sourcePort,
        c.rule,
        c.chain,
        c.process,
        c.geoip,
        c.inboundUser,
        c.sniffHost,
        c.remoteDestination,
        c.inboundName,
        c.dnsMode,
        _endpoint(c.destinationIp, c.destinationPort),
        _endpoint(c.sourceIp, c.sourcePort)
      ].join('\n').toLowerCase();
  Set<String> _sourceSet = {};
  List<String> _sources = const [];
  Object? _viewKey;
  List<_Row> _visible = const [];
  int _dataVersion = 0;

  bool? _tablet;
  int _layoutRequest = 0;
  Map<String, Map<String, dynamic>> _groupOverrides = const {};
  Map<String, dynamic> _groupCatalog = const {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tablet = TabletLayout.isTablet(View.of(context));
    if (_tablet == tablet) return;
    _tablet = tablet;
    _loadLayout();
  }

  Future<void> _loadLayout() async {
    final request = ++_layoutRequest;
    final tablet = _tablet ?? false;
    final store = ConnectionSettingsStore.instance;
    final id = store.activeDevice?.id;
    Map<String, String> layout;
    try {
      layout = await ConnectionPanelPreferences.instance.load(
        tablet: tablet,
        deviceId: id,
      );
    } catch (_) {
      layout = ConnectionPanelPreferences.defaults(tablet: tablet);
    }
    if (!mounted || id != store.activeDevice?.id || request != _layoutRequest) {
      return;
    }
    final raw = layout['config/connection-card-lines'];
    _lines = raw == null
        ? const []
        : (jsonDecode(raw) as List)
            .map((line) => (line as List).cast<String>())
            .toList();
    setState(() => _layout = layout);
    unawaited(_loadGroupIcons(id, request));
  }

  Future<void> _loadGroupIcons(String? device, int request) async {
    bool current() =>
        mounted &&
        request == _layoutRequest &&
        device == ConnectionSettingsStore.instance.activeDevice?.id;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!current()) return;
      setState(() => _groupOverrides = GroupIcons.read(prefs, device));
      if (widget.hub != null || device == null) return;
      final catalog = await ClashService.instance.proxyCatalog();
      if (current()) setState(() => _groupCatalog = catalog);
    } catch (_) {
      // An unavailable icon catalog must not block connection data.
    }
  }

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void didUpdateWidget(NativeConnections oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active == oldWidget.active) return;
    timer?.cancel();
    last = null;
    if (widget.active) {
      _loadLayout();
      _refresh();
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!widget.active || _paused || loading) return;
    timer?.cancel();
    final generation = ConnectionSettingsStore.instance.deviceGeneration;
    if (_deviceGeneration != generation) {
      _deviceGeneration = generation;
      _closed.clear();
      _dataVersion++;
      rows = [];
      _source = null;
      last = null;
    }
    loading = true;
    try {
      final snapshot = await hub.refresh(force: true, includeProviders: false);
      if (!mounted ||
          !widget.active ||
          _paused ||
          generation != ConnectionSettingsStore.instance.deviceGeneration) {
        return;
      }
      final now = snapshot.updatedAt;
      final elapsed =
          last == null ? 0 : now.difference(last!).inMilliseconds / 1000;
      final previous = {for (final r in rows) r.entry.id: r.entry};
      double speed(int bytes, int? old, int api) {
        if (api > 0 || old == null || elapsed <= 0 || bytes < old) {
          return api.toDouble();
        }
        return (bytes - old) / elapsed;
      }

      last = now;
      final liveIds = snapshot.connections.map((entry) => entry.id).toSet();
      _closed.removeWhere((id, _) => liveIds.contains(id));
      for (final row in rows) {
        if (!liveIds.contains(row.entry.id)) _rememberClosed(row);
      }
      rows = [
        for (final c in snapshot.connections)
          (
            entry: c,
            down: speed(c.download, previous[c.id]?.download, c.apiDownSpeed),
            up: speed(c.upload, previous[c.id]?.upload, c.apiUpSpeed)
          )
      ];
      _dataVersion++;
      failed = false;
    } catch (_) {
      failed = true;
    } finally {
      loading = false;
      if (mounted && widget.active) {
        setState(() {});
        if (!_paused) {
          timer = Timer(Duration(seconds: failed ? 4 : 1), _refresh);
        }
      }
    }
  }

  void _rememberClosed(_Row row) {
    if (row.entry.id.isEmpty) return;
    _closed[row.entry.id] = (entry: row.entry, down: 0, up: 0);
    if (_closed.length > 300) _closed.remove(_closed.keys.first);
  }

  Future<void> _disconnect(ConnectionEntry entry) async {
    if (closing || entry.id.isEmpty) return;
    final generation = ConnectionSettingsStore.instance.deviceGeneration;
    setState(() => closing = true);
    try {
      await ClashService.instance.closeConnection(entry.id);
      if (!mounted ||
          generation != ConnectionSettingsStore.instance.deviceGeneration) {
        return;
      }
      hub.removeConnection(entry.id);
      for (final row in rows.where((r) => r.entry.id == entry.id)) {
        _rememberClosed(row);
      }
      _dataVersion++;
      rows.removeWhere((row) => row.entry.id == entry.id);
      await _refresh();
    } catch (_) {
      if (mounted) {
        AppFeedback.showSnackBar(context, tr('操作失败，请重试'),
            tone: AppFeedbackTone.error);
      }
    } finally {
      if (mounted) setState(() => closing = false);
    }
  }

  void _toggleRefresh() {
    timer?.cancel();
    last = null;
    setState(() => _paused = !_paused);
    if (!_paused) unawaited(_refresh());
  }

  Future<void> _disconnectAll() async {
    if (closing || rows.isEmpty || _scope == _Scope.closed) return;
    final store = ConnectionSettingsStore.instance;
    final generation = store.deviceGeneration;
    final confirm = await AppPopup.dialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: Text(tr('断开全部连接')),
        content: Text(tr('将断开全部 {count} 条活动连接，包括筛选范围以外的连接。')
            .replaceAll('{count}', rows.length.toString())),
        actions: [
          AppActionButton(
              variant: AppButtonVariant.text,
              onPressed: () => AppPopup.close(context, false),
              child: Text(tr('取消'))),
          AppActionButton(
              variant: AppButtonVariant.danger,
              onPressed: () => AppPopup.close(context, true),
              child: Text(tr('断开全部连接'))),
        ],
      ),
    );
    if (!mounted ||
        confirm != true ||
        closing ||
        generation != store.deviceGeneration) {
      return;
    }
    setState(() => closing = true);
    try {
      await ClashService.instance.closeAllConnections();
      if (!mounted || generation != store.deviceGeneration) return;
      for (final row in rows) {
        _rememberClosed(row);
      }
      hub.removeConnections(rows.map((row) => row.entry.id).toSet());
      _dataVersion++;
      rows = [];
    } catch (_) {
      if (mounted) {
        AppFeedback.showSnackBar(context, tr('操作失败，请重试'),
            tone: AppFeedbackTone.error);
      }
    } finally {
      if (mounted) {
        setState(() => closing = false);
        if (generation == store.deviceGeneration) unawaited(_refresh());
      }
    }
  }

  String _sourceLabel(ConnectionEntry c) =>
      c.type.toLowerCase() == 'inner' && c.sourceIp.isEmpty
          ? c.type
          : c.sourceIp;
  String _host(ConnectionEntry c) => c.host.isEmpty ? c.destinationIp : c.host;

  String _endpoint(String host, String port) {
    if (host.isEmpty || port.isEmpty) return host;
    return host.contains(':') ? '[$host]:$port' : '$host:$port';
  }

  List<String> _chainNames(ConnectionEntry c) {
    if (c.chainList.isEmpty) return [c.chain];
    if (_layout?['config/show-full-proxy-chain'] == 'false') {
      final group = c.chainList.first;
      final node = c.chainList.last;
      return group == node ? [node] : [group, node];
    }
    return _layout?['config/proxy-chain-direction'] == 'reverse'
        ? c.chainList.reversed.toList()
        : c.chainList;
  }

  String _chain(ConnectionEntry c) => _chainNames(c).join(' → ');

  TextSpan _chainSpan(ConnectionEntry c) => GroupIcons.path(
        _chainNames(c),
        overrides: _groupOverrides,
        catalog: _groupCatalog,
      );

  void _details(ConnectionEntry c) {
    final fields = <(String, String)>[
      ('目标地址', _host(c)),
      (
        '来源 IP',
        c.sourceIp.isEmpty
            ? _sourceLabel(c)
            : _endpoint(c.sourceIp, c.sourcePort)
      ),
      ('传输协议', _connectionType(c)),
      ('嗅探域名', c.sniffHost),
      ('远端地址', c.remoteDestination),
      ('GeoIP', c.geoip),
      ('进程', c.process),
      ('入站名称', c.inboundName),
      ('代理链路', _chain(c)),
      ('规则', c.rule),
      ('连接时间', c.startTime.toLocal().toString().split('.').first),
      (
        '累计流量',
        '↓ ${TrafficFormatter.formatBytes(c.download)}   ↑ ${TrafficFormatter.formatBytes(c.upload)}'
      ),
    ];
    var selected = 0;
    AppPopup.sheet<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SizedBox(
          height: MediaQuery.sizeOf(context).height * .72,
          child: Column(
            children: [
              AppSheetHeader.custom(
                content: PanelSelector(
                  labels: [tr('简介'), tr('详情')],
                  selected: selected,
                  onSelected: (value) => update(() => selected = value),
                ),
              ),
              const AppSheetDivider.header(),
              Expanded(
                child: ListView(
                  key: ValueKey(selected),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  children: selected == 0
                      ? [
                          for (final (label, value) in fields)
                            if (value.isNotEmpty)
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(tr(label),
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelMedium),
                                    const SizedBox(height: 4),
                                    if (label == '代理链路')
                                      SelectionArea(
                                        child: Text.rich(_chainSpan(c)),
                                      )
                                    else
                                      SelectableText(value),
                                  ],
                                ),
                              ),
                        ]
                      : [
                          SelectableText(
                            const JsonEncoder.withIndent('  ').convert(c.raw),
                            style: const TextStyle(
                                fontFamily: 'monospace', fontSize: 13),
                          ),
                        ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _connectionType(ConnectionEntry c) =>
      [c.network, c.type].where((value) => value.isNotEmpty).join(' · ');

  String _connectionAge(ConnectionEntry entry) {
    final elapsed = DateTime.now().difference(entry.startTime);
    if (elapsed.inDays > 0) return tr('${elapsed.inDays}天前');
    if (elapsed.inHours > 0) return tr('${elapsed.inHours}小时前');
    if (elapsed.inMinutes > 0) return tr('${elapsed.inMinutes}分钟前');
    return tr('${elapsed.inSeconds.clamp(0, 59)}秒前');
  }

  Text? _field(_Row row, String key, ColorScheme scheme) {
    final c = row.entry;
    final value = switch (key) {
      'host' => _host(c),
      'type' => _connectionType(c),
      'inboundUser' => c.inboundUser,
      'process' => c.process,
      'rule' => c.rule,
      'chains' => _chain(c),
      'outbound' => c.chainList.lastOrNull ?? c.chain,
      'dlSpeed' => '↓ ${TrafficFormatter.formatSpeed(row.down)}',
      'ulSpeed' => '↑ ${TrafficFormatter.formatSpeed(row.up)}',
      'dl' => '↓ ${TrafficFormatter.formatBytes(c.download)}',
      'ul' => '↑ ${TrafficFormatter.formatBytes(c.upload)}',
      'connectTime' => _connectionAge(c),
      'sourceIP' => _sourceLabel(c),
      'sourcePort' => c.sourcePort,
      'sniffHost' => c.sniffHost,
      'destination' => _endpoint(c.destinationIp, c.destinationPort),
      'destinationType' => c.dnsMode,
      'geoip' => c.geoip.isEmpty ? '—' : c.geoip,
      'remoteAddress' => c.remoteDestination,
      _ => '',
    };
    if (value.isEmpty) return null;
    final color = switch (key) {
      'host' => scheme.onSurface,
      'dl' || 'dlSpeed' => scheme.primary,
      'ul' || 'ulSpeed' => scheme.successGreen,
      _ => scheme.onSurfaceVariant,
    };
    if (key == 'chains') {
      return Text.rich(
        _chainSpan(c),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: color, fontSize: 13),
      );
    }
    return Text(
      value,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
          color: color,
          fontSize: key == 'host' ? 15 : 13,
          fontWeight: key == 'host' ? FontWeight.w600 : FontWeight.normal),
    );
  }

  Widget _card(_Row row, List<List<String>> lines) {
    final c = row.entry;
    final scheme = Theme.of(context).colorScheme;
    const wide = {
      'host',
      'chains',
      'rule',
      'process',
      'destination',
      'sourceIP',
      'sniffHost',
      'remoteAddress',
      'outbound'
    };
    const numeric = {
      'dl',
      'ul',
      'dlSpeed',
      'ulSpeed',
      'connectTime',
      'sourcePort'
    };
    List<Widget> fields(List<String> keys, double width) {
      final textFields = <String, Text>{};
      final deduped = keys.toSet();
      for (final key in deduped) {
        if (_field(row, key, scheme) case final field?) textFields[key] = field;
      }
      final showClose = deduped.contains('close') && !_closed.containsKey(c.id);
      if (textFields.isEmpty && !showClose) return [];

      final metricCount = textFields.keys.where(numeric.contains).length;
      final words = textFields.length - metricCount;
      final fieldCount = textFields.length + (showClose ? 1 : 0);
      const gap = 4.0;
      final available = (width -
              (showClose ? AppControlLayout.touchTarget : 0) -
              gap * (fieldCount - 1))
          .clamp(0.0, width)
          .toDouble();
      final metricWidth = metricCount == 0
          ? 0.0
          : available * (words == 0 ? 1 : .60) / metricCount;

      final children = <Widget>[];
      for (final key in deduped) {
        if (key == 'close' && showClose) {
          children.add(AppIconButton(
            tooltip: tr('断开连接'),
            icon: const Icon(Icons.close_rounded, size: 16),
            onPressed: closing || c.id.isEmpty ? null : () => _disconnect(c),
          ));
        } else if (textFields[key] case final field?) {
          if (numeric.contains(key)) {
            final width = TextPainter.computeWidth(
              text: TextSpan(
                  text: field.data,
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.merge(field.style)),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: 1,
            ).ceilToDouble().clamp(0.0, metricWidth).toDouble();
            children.add(SizedBox(
                width: width,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerEnd,
                  child: field,
                )));
          } else {
            children.add(Expanded(
              flex: wide.contains(key) ? 3 : 2,
              child: field,
            ));
          }
        }
      }
      return [
        if (words == 0 && metricCount > 0) const Spacer(),
        for (final (index, child) in children.indexed) ...[
          if (index > 0) const SizedBox(width: gap),
          child,
        ],
      ];
    }

    return Material(
      color: scheme.surface,
      shape: AppControlLayout.groupShape,
      clipBehavior: Clip.antiAlias,
      child: AppInkWell(
        onTap: () => _details(c),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: LayoutBuilder(builder: (context, constraints) {
            final showInternal = c.type.toLowerCase() == 'inner' &&
                !lines.any((line) =>
                    line.contains('type') ||
                    (c.sourceIp.isEmpty && line.contains('sourceIP')));
            final rows = [
              for (final line in lines)
                for (var offset = 0; offset < line.length; offset += 4)
                  fields(
                      line.skip(offset).take(4).toList(), constraints.maxWidth),
            ].where((line) => line.isNotEmpty).toList();
            final visibleRows = rows.isEmpty
                ? [
                    fields(['host', 'close'], constraints.maxWidth)
                  ]
                : rows;
            return Column(
              spacing: 4,
              children: [
                if (showInternal)
                  Row(children: [
                    Text(c.type,
                        style: TextStyle(
                            fontSize: 13, color: scheme.onSurfaceVariant))
                  ]),
                for (final line in visibleRows)
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 20),
                    child: Row(children: line),
                  ),
              ],
            );
          }),
        ),
      ),
    );
  }

  static String _scopeLabel(_Scope scope) => switch (scope) {
        _Scope.active => tr('活跃'),
        _Scope.closed => tr('已关闭'),
        _Scope.all => tr('全部'),
      };

  static const _orderGroups = {
    '基本': {
      _Order.host: '目标地址',
      _Order.type: '传输协议',
      _Order.rule: '规则',
      _Order.chains: '代理链路',
      _Order.time: '连接时间',
    },
    '流量信息': {
      _Order.downSpeed: '下载速度',
      _Order.upSpeed: '上传速度',
      _Order.download: '下载量',
      _Order.upload: '上传量',
    },
    '来源与目标': {
      _Order.source: '来源 IP',
      _Order.inboundUser: '入站用户',
    },
  };

  String get _orderLabel => _orderGroups.values
      .firstWhere((group) => group.containsKey(_order))[_order]!;

  Future<void> _chooseOrder() async {
    final sort = await AppPopup.sheet<_Order>(
      context: context,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppSheetHeader(title: tr('排序')),
          const AppSheetDivider.header(),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 12),
              children: [
                for (final (index, group) in _orderGroups.entries.indexed) ...[
                  if (index > 0)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Padding(
                        padding:
                            const EdgeInsetsDirectional.only(start: 16, top: 8),
                        child: SizedBox(
                          width: 32,
                          child: Divider(
                              height: 1,
                              thickness: 1,
                              color: AppPalette.of(context).border),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                    child: Semantics(
                      header: true,
                      child: Text(tr(group.key),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppPalette.of(context).textSecondary,
                          )),
                    ),
                  ),
                  for (final option in group.value.entries)
                    AppSheetOptionTile(
                      label: tr(option.value),
                      selected: _order == option.key,
                      onTap: () => AppPopup.close(context, option.key),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
    if (!mounted || sort == null || sort == _order) return;
    setState(() {
      _order = sort;
      _descending = switch (sort) {
        _Order.host ||
        _Order.type ||
        _Order.rule ||
        _Order.chains ||
        _Order.source ||
        _Order.inboundUser =>
          false,
        _ => true,
      };
    });
  }

  Future<void> _saveChainOption(String key, String value) async {
    if (_savingChain) return;
    setState(() => _savingChain = true);
    final device = ConnectionSettingsStore.instance;
    final generation = device.deviceGeneration;
    try {
      await ConnectionPanelPreferences.instance.save(
        {key: value},
        tablet: _tablet ?? false,
        deviceId: device.activeDevice?.id,
        isCurrent: () => mounted && generation == device.deviceGeneration,
      );
      if (!mounted || generation != device.deviceGeneration) return;
      setState(() => _layout = {...?_layout, key: value});
    } catch (_) {
      if (mounted) {
        AppFeedback.showSnackBar(context, tr('保存设置失败，请重试'),
            tone: AppFeedbackTone.error);
      }
    } finally {
      if (mounted) setState(() => _savingChain = false);
    }
  }

  // Derive text once per row, not once for each comparison.
  void _sort(List<_Row> visible) {
    final keys = <ConnectionEntry, String>{};
    String key(ConnectionEntry c) => keys[c] ??= (switch (_order) {
          _Order.host => _host(c),
          _Order.type => _connectionType(c),
          _Order.rule => c.rule,
          _Order.chains => _chain(c),
          _Order.source => _sourceLabel(c),
          _Order.inboundUser => c.inboundUser,
          _ => '',
        })
            .toLowerCase();
    visible.sort((a, b) {
      final result = switch (_order) {
        _Order.time => a.entry.startTime.compareTo(b.entry.startTime),
        _Order.downSpeed => a.down.compareTo(b.down),
        _Order.upSpeed => a.up.compareTo(b.up),
        _Order.download => a.entry.download.compareTo(b.entry.download),
        _Order.upload => a.entry.upload.compareTo(b.entry.upload),
        _ => key(a.entry).compareTo(key(b.entry)),
      };
      return result != 0
          ? (_descending ? -result : result)
          : a.entry.id.compareTo(b.entry.id);
    });
  }

  Widget _controls(List<_Row> visible, List<String> sources) {
    final fullChain = _layout?['config/show-full-proxy-chain'] != 'false';
    final count = _scope == _Scope.all
        ? '${visible.where((row) => !_closed.containsKey(row.entry.id)).length}/${visible.length}'
        : '${visible.length}';
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final compact =
        keyboard > 0 && MediaQuery.sizeOf(context).height - keyboard < 340;
    if (compact) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 3),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                flex: 5,
                child: PanelSelector(
                  labels: _Scope.values.map(_scopeLabel).toList(),
                  selected: _scope.index,
                  count: count,
                  onSelected: (index) =>
                      setState(() => _scope = _Scope.values[index]),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: Row(children: [
                  Expanded(
                    child: AppSelectionPicker(
                      label: tr(_orderLabel),
                      tooltip: tr('排序'),
                      onTap: _chooseOrder,
                      minVisibleHeight: AppControlLayout.touchTarget,
                      fillWidth: true,
                      compact: true,
                    ),
                  ),
                  AppIconButton(
                    tooltip: tr(_descending ? '改为升序' : '改为降序'),
                    icon: Icon(
                        _descending ? Icons.arrow_downward : Icons.arrow_upward,
                        size: 18),
                    onPressed: () => setState(() => _descending = !_descending),
                  ),
                ]),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: AppSelect<String>(
                  value: _source ?? '',
                  options: {
                    '': tr('全部来源'),
                    if (_source != null) _source!: _source!,
                    for (final source in sources) source: source
                  },
                  placeholder: _source ?? tr('全部来源'),
                  tooltip: tr('来源 IP'),
                  compact: true,
                  minVisibleHeight: 42,
                  fillWidth: true,
                  onChanged: (source) =>
                      setState(() => _source = source.isEmpty ? null : source),
                ),
              ),
              const SizedBox(width: 8),
              for (final button in [
                AppIconButton(
                  tooltip: tr(fullChain ? '显示简短代理链' : '显示完整代理链'),
                  icon: Icon(
                      fullChain ? Icons.link_rounded : Icons.short_text_rounded,
                      size: 20),
                  onPressed: _layout == null || _savingChain
                      ? null
                      : () => _saveChainOption(
                          'config/show-full-proxy-chain', '${!fullChain}'),
                ),
                AppIconButton(
                  tooltip: tr(_paused ? '继续刷新连接' : '暂停刷新连接'),
                  icon: Icon(
                      _paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                      size: 20),
                  onPressed: _toggleRefresh,
                ),
                AppIconButton(
                  tooltip: tr('断开全部连接'),
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: closing || rows.isEmpty || _scope == _Scope.closed
                      ? null
                      : _disconnectAll,
                ),
              ])
                SizedBox.square(
                    dimension: AppControlLayout.touchTarget, child: button),
            ],
          ),
        ],
      ),
    );
  }

  Widget _searchField() => PanelSearchField(
        key: const ValueKey('connections_search'),
        active: widget.active,
        controller: _search,
        decoration: InputDecoration(
            hintText: tr('搜索连接'),
            isDense: true,
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _search.text.isEmpty
                ? null
                : AppIconButton(
                    tooltip: tr('清空'),
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(_search.clear))),
        onChanged: (_) => setState(() {}),
      );

  @override
  Widget build(BuildContext context) {
    final lines = _lines;
    final search = _search.text.trim().toLowerCase();
    final viewKey =
        (_dataVersion, _scope, _source, search, _order, _descending, _layout);
    if (_viewKey != viewKey) {
      _viewKey = viewKey;
      final sources = <String>{};
      final visible = <_Row>[];
      void collect(Iterable<_Row> entries) {
        for (final row in entries) {
          final label = _sourceLabel(row.entry);
          if (label.isNotEmpty) sources.add(label);
          if (_source != null && label != _source) continue;
          if (search.isEmpty || _searchable(row.entry).contains(search)) {
            visible.add(row);
          }
        }
      }

      if (_scope != _Scope.closed) collect(rows);
      if (_scope != _Scope.active) collect(_closed.values);
      if (sources.length != _sourceSet.length ||
          !_sourceSet.containsAll(sources)) {
        _sourceSet = sources;
        _sources = sources.toList()..sort();
      }
      _sort(visible);
      _visible = visible;
    }
    final visible = _visible;
    final sources = _sources;
    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        centerTitle: true,
        title: Text(tr('连接'), style: AppControlLayout.pageTitle),
      ),
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          ColoredBox(
              color: Theme.of(context).colorScheme.surface,
              child: _controls(visible, sources)),
          Expanded(
            child: CustomScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                PanelToolbar.floatingSearch(context,
                    child: Center(child: _searchField())),
                if (failed && !_paused)
                  SliverToBoxAdapter(
                    child: Center(
                      child: AppActionButton(
                          variant: AppButtonVariant.text,
                          onPressed: _refresh,
                          child: Text(tr('重试'))),
                    ),
                  ),
                if (_layout == null || visible.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: _layout == null || (loading && !_paused)
                          ? const CircularProgressIndicator()
                          : Column(mainAxisSize: MainAxisSize.min, children: [
                              Text(tr(failed
                                  ? '操作失败，请重试'
                                  : search.isNotEmpty
                                      ? '没有匹配的连接'
                                      : _source != null
                                          ? '当前来源暂无连接'
                                          : _scope == _Scope.closed
                                              ? '暂无已关闭的连接'
                                              : _scope == _Scope.active
                                                  ? '暂无活动连接'
                                                  : '暂无连接')),
                              if (search.isNotEmpty || _source != null)
                                AppActionButton(
                                    variant: AppButtonVariant.text,
                                    onPressed: () => setState(() {
                                          _source = null;
                                          _search.clear();
                                        }),
                                    child: Text(tr('清除筛选'))),
                            ]),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                    sliver: SliverList.separated(
                      itemCount: visible.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, index) {
                        final row = visible[index];
                        return KeyedSubtree(
                          key: ValueKey(row.entry.id),
                          child: _card(row, lines),
                        );
                      },
                    ),
                  ),
                SliverToBoxAdapter(
                  child: SizedBox(
                      height: AdaptiveScrollPadding.page(context, bottom: 12)
                          .bottom),
                ),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}
