import 'panel_selector.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:shared_preferences/shared_preferences.dart';
import '../../services/connection_settings_store.dart';
import 'proxy_latency.dart';
import 'group_icons.dart';
import 'group_icon_sheet.dart';
import 'proxy_provider_config.dart';
import '../../utils/traffic_formatter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../../l10n/app_locale.dart';
import '../../services/clash_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/adaptive_ui.dart';
import '../../widgets/app_buttons.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/app_popup.dart';
import '../../services/web_panel_service.dart';
import '../../widgets/sliding_selector.dart';

class NativeProxies extends StatefulWidget {
  const NativeProxies({
    super.key,
    required this.active,
    this.service,
    this.loadProviderConfig = ProxyProviderConfig.load,
  });
  final bool active;
  final ClashService? service;
  final Future<List<String>> Function() loadProviderConfig;
  @override
  State<NativeProxies> createState() => _NativeProxiesState();
}

class _NativeProxiesState extends State<NativeProxies> {
  ClashService get api => widget.service ?? ClashService.instance;
  Map<String, dynamic> catalog = {};
  List<String> groups = [];
  final _providerNames = <String>{};
  List<String> providerGroups = const [];
  final providerCatalog = <String, dynamic>{};
  final _selectedTab = ValueNotifier(0);
  bool get subscriptions => _selectedTab.value == 1;
  List<String> _providerOrder = const [];
  Future<List<String>>? _orderRead;
  bool _readingProviderOrder = false;
  bool _providersFailed = false;
  Iterable<String> get visibleGroups => subscriptions ? providerGroups : groups;

  Map<String, dynamic> get entries => subscriptions ? providerCatalog : catalog;
  String _name(String id) =>
      (providerCatalog[id] as Map?)?['name'] as String? ?? id;
  final delays = ProxyLatency();
  final search = TextEditingController();
  final store = ConnectionSettingsStore.instance;
  late final int generation;
  late final String? device;

  Map<String, Map<String, dynamic>> icons = {};
  final testing = <String>{}, testingGroups = <String>{};
  final pending = <String>{};
  bool get valid =>
      mounted &&
      generation == store.deviceGeneration &&
      device == store.activeDevice?.id;
  static const duration = Duration(milliseconds: 280);
  final expanded = <String>{};
  final scroll = ScrollController();
  bool busy = false, failed = false;
  String? _updatingProvider;
  bool _editingIcons = false;
  int _testEpoch = 0;
  String query = '';
  @override
  void initState() {
    super.initState();
    generation = store.deviceGeneration;
    device = store.activeDevice?.id;
    if (widget.active) {
      _readProviderOrder();
      _run(_load);
    }
  }

  @override
  void didUpdateWidget(NativeProxies oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active && oldWidget.active) _testEpoch++;
    if (widget.active && !oldWidget.active) {
      _readProviderOrder();
      _run(_load);
    }
  }

  @override
  void dispose() {
    _selectedTab.dispose();
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      await action();
    } catch (_) {
      if (!mounted) return;
      failed = true;
      if (widget.active) {
        AppFeedback.showSnackBar(context, tr('操作失败，请重试'),
            tone: AppFeedbackTone.error);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!valid) return;
    delays.configure(prefs, device);
    icons = GroupIcons.read(prefs, device);
    await _refreshCatalog();
  }

  // Start with the catalog load so subscriptions can render in YAML order.
  Future<void> _readProviderOrder() async {
    _readingProviderOrder = true;
    final read = _orderRead = Future.sync(widget.loadProviderConfig);
    var order = _providerOrder;
    try {
      order = await read;
    } catch (_) {
      // Keep the last known order when the active YAML is unavailable.
    }
    if (!valid || read != _orderRead) return;
    setState(() {
      _providerOrder = order;
      providerGroups = _orderedProviders();
      _readingProviderOrder = false;
    });
  }

  String _providerId(String name) =>
      '${ProxyLatency.providerPrefix}group:$name';

  List<String> _orderedProviders() => {
        ..._providerOrder.where(_providerNames.contains),
        ..._providerNames,
      }.map(_providerId).toList();

  Future<void> _updateProvider(String group) => _run(() async {
        _updatingProvider = group;
        try {
          await api.updateProxyProvider(_name(group));
          if (valid) await _refreshCatalog();
        } finally {
          _updatingProvider = null;
        }
      });

  int _request = 0;
  Future<void> _refreshCatalog({bool afterTest = false}) async {
    final request = ++_request;
    var providersFailed = false;
    final results = await Future.wait([
      api.proxyCatalog(),
      api.proxyProviders().catchError((Object _) {
        providersFailed = true;
        return <String, dynamic>{};
      }),
    ]);
    if (!valid || request != _request) return;
    final data = results.first;
    _providersFailed = providersFailed;
    if (!providersFailed) _setProviders(results.last);
    final provided = <String, dynamic>{};
    for (final node in providerCatalog.values.whereType<Map>()) {
      if (node['provider'] is String) provided[node['name']] = node;
    }
    final global = data['GLOBAL'];
    final order = <String>{
      if (global is Map && global['all'] is List)
        ...(global['all'] as List).whereType<String>(),
      ...data.keys
    };
    groups = order.where((name) {
      final item = data[name];
      return item is Map && item['all'] is List && item['hidden'] != true;
    }).toList();
    catalog = {...provided, ...data};
    // Normalize once per snapshot instead of copying every group on each tap.
    for (final group in groups) {
      final item = data[group] as Map;
      catalog[group] = {
        ...item,
        'all': (item['all'] as List).whereType<String>().toList(),
      };
    }
    for (final name in provided.keys) {
      final direct = data[name];
      if (direct is! Map || direct['all'] is List) continue;
      final hint = direct['provider-name'];
      final provider = hint is String
          ? providerCatalog[ProxyLatency.providerKey(hint, name)]
          : provided[name];
      if (provider is Map) {
        catalog[name] = {
          ...provider,
          ...direct,
          'provider': provider['provider']
        };
      }
    }
    delays.reconcile(catalog, providers: false, afterTest: afterTest);
    delays.reconcile(providerCatalog, providers: true, afterTest: afterTest);
    expanded.retainAll([...groups, ...providerGroups]);
  }

  void _setProviders(Map<String, dynamic> providers) {
    _providerNames.clear();
    providerCatalog.clear();
    for (final entry in providers.entries) {
      final value = entry.value;
      if (value is! Map || value['proxies'] is! List) continue;
      if (entry.key == 'default' ||
          value['name'] == 'default' ||
          value['vehicleType'] == 'Compatible' ||
          value['type'] == 'Rule') {
        continue;
      }
      final groupId = _providerId(entry.key);
      final nodes = <String>[];
      for (final node in (value['proxies'] as List).whereType<Map>()) {
        final name = node['name'];
        if (name is! String || name.isEmpty) continue;
        final id = ProxyLatency.providerKey(entry.key, name);
        nodes.add(id);
        providerCatalog[id] = {...node, 'provider': entry.key};
      }
      _providerNames.add(entry.key);
      providerCatalog[groupId] = {
        'name': entry.key,
        'all': nodes,
        'type': value['vehicleType'],
        'icon': value['icon'],
        'traffic': ProviderTraffic.fromProvider(entry.key, value),
        'updatedAt': DateTime.tryParse('${value['updatedAt']}'),
        'providerGroup': true
      };
    }
    providerGroups = _orderedProviders();
  }

  void _switchTab(int index) {
    final next = index == 1;
    if (next == subscriptions) return;
    FocusScope.of(context).unfocus();
    if (scroll.hasClients && scroll.offset != 0) scroll.jumpTo(0);
    if (search.text.isNotEmpty) search.clear();
    query = '';
    _selectedTab.value = index;
    if (failed || (next && _providersFailed)) _run(_load);
  }

  Map<String, String> _targets(String group) => {
        for (final member
            in (entries[group]['all'] as List).whereType<String>())
          if (ProxyLatency.target(entries, member) case final String leaf)
            member: leaf,
      };

  Future<void> _test(String name, {bool group = false}) async {
    if (!valid || testingGroups.contains(name)) return;
    final targets = group ? _targets(name) : {name: name};
    final nodes = targets.values.toSet();
    if (nodes.isEmpty || nodes.any(pending.contains)) return;
    final item = entries[name];
    final type = item is Map ? item['type']?.toString().toLowerCase() : null;
    bool isDirect(String node) =>
        (entries[node] as Map?)?['type']?.toString().toLowerCase() ==
            'direct' ||
        _name(node) == 'DIRECT';
    final directNodes = nodes.where(isDirect).toSet();
    final individual = !group ||
        directNodes.isNotEmpty ||
        item['providerGroup'] == true ||
        const {'selector', 'smart', 'loadbalance'}.contains(type) ||
        targets.entries.any((e) => e.key != e.value) ||
        targets.length != (item['all'] as List).length;
    pending.addAll(nodes);
    setState(() {
      testing.addAll(nodes);
      if (group) testingGroups.add(name);
    });
    final epoch = _testEpoch;
    Timer? progress;
    final providerNodes = entries;
    final noticeKey = Object();
    var successes = 0;
    var finished = 0;
    void notify(String message, AppFeedbackTone tone,
        {Duration? displayDuration}) {
      if (mounted && valid && widget.active) {
        AppFeedback.showSnackBar(context, '${_name(name)}\n$message',
            tone: tone, noticeKey: noticeKey, duration: displayDuration);
      }
    }

    void record(String node, dynamic delay) {
      if (delay is! num) return;
      delays.record(node, delay.toInt());
      if (delay > 0) successes++;
    }

    try {
      if (individual) {
        final queue = nodes.iterator;
        Future<void> worker() async {
          while (valid &&
              widget.active &&
              epoch == _testEpoch &&
              queue.moveNext()) {
            final node = queue.current;
            try {
              final provider = providerNodes[node];
              final result = await api.testProxyDelay(
                  provider is Map && provider['name'] is String
                      ? provider['name'] as String
                      : node,
                  batch: group,
                  direct: directNodes.contains(node),
                  provider:
                      provider is Map ? provider['provider'] as String? : null);
              if (valid) record(node, result['delay']);
            } catch (_) {
              if (valid) record(node, 0);
            } finally {
              if (mounted && group) {
                testing.remove(node);
                finished++;
                progress ??= Timer(const Duration(milliseconds: 120), () {
                  progress = null;
                  if (!valid || !widget.active || epoch != _testEpoch) return;
                  setState(() {});
                  notify(
                      tr('测速进度 {done}/{total}')
                          .replaceAll('{done}', '$finished')
                          .replaceAll('{total}', '${nodes.length}'),
                      AppFeedbackTone.info,
                      displayDuration: const Duration(seconds: 8));
                });
              }
            }
          }
        }

        await Future.wait(
            List.generate(math.min(5, nodes.length), (_) => worker()));
      } else {
        final result = await api.testProxyDelay(name, group: true);
        if (!valid) return;
        for (final entry in targets.entries) {
          record(entry.value, result[entry.key] ?? 0);
        }
      }
      if (!valid) return;
      progress?.cancel();
      if (individual && group && finished < nodes.length) {
        notify(
            tr('测速已停止，完成 {done}/{total}')
                .replaceAll('{done}', '$finished')
                .replaceAll('{total}', '${nodes.length}'),
            AppFeedbackTone.info);
        return;
      }
      if (!busy && widget.active) {
        try {
          await _refreshCatalog(afterTest: true);
        } catch (_) {
          // Keep the direct readings when the optional refresh is unavailable.
        }
      }
      if (!valid) return;
      if (group) {
        notify(
            tr('测速完成，{success} 个成功，{failure} 个超时')
                .replaceAll('{success}', '$successes')
                .replaceAll('{failure}', '${nodes.length - successes}'),
            successes == nodes.length
                ? AppFeedbackTone.success
                : AppFeedbackTone.warning);
      } else if (successes == 0) {
        notify(tr('测速超时'), AppFeedbackTone.error);
      }
    } catch (_) {
      notify(tr('操作失败，请重试'), AppFeedbackTone.error);
    } finally {
      progress?.cancel();
      pending.removeAll(nodes);
      if (mounted) {
        setState(() {
          testing.removeAll(nodes);
          if (group) testingGroups.remove(name);
        });
      }
    }
  }

  Widget _reading(String target) {
    final ms = delays[target] ?? 0;
    final running = testing.contains(target);
    final tap = pending.contains(target) ? null : () => _test(target);
    if (ms <= 0 || running) {
      return AppIconButton(
          tooltip: tr('测速'),
          iconSize: 19,
          icon: const Icon(Icons.bolt_rounded),
          loading: running,
          onPressed: tap);
    }
    return AppActionButton(
        variant: AppButtonVariant.text,
        style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            minimumSize: const Size.square(AppControlLayout.touchTarget)),
        onPressed: tap,
        child: Text('$ms ms',
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: delays.color(context, ms),
                fontFeatures: const [FontFeature.tabularFigures()])));
  }

  String _description(Map? node) {
    final protocol = (node?['type']?.toString() ?? '')
        .toLowerCase()
        .replaceFirst('shadowsocks', 'ss')
        .replaceFirst('hysteria', 'hy')
        .replaceFirst('wireguard', 'wg');
    return [
      if (protocol.isNotEmpty) protocol,
      if (node?['udp'] == true) node?['xudp'] == true ? 'xudp' : 'udp',
      if (node?['tun'] == true) 'tun',
      if (node?['utp'] == true) 'utp',
    ].join(' / ');
  }

  Widget _node(String group, String name, double width) {
    final scheme = Theme.of(context).colorScheme;
    final current = entries[group];
    final selected = current['now'] == name;
    final raw = entries[name];
    final node = raw is Map ? raw : null;
    final groupIcon = node?['all'] is List
        ? GroupIcons.marker(name, overrides: icons, catalog: entries)
        : null;
    final displayName = _name(name);
    final flag = groupIcon == null ? GroupIcons.flag(displayName) : null;
    final title = groupIcon != null
        ? GroupIcons.label(displayName).$1
        : flag == null
            ? displayName
            : displayName.replaceFirst(flag, '').trim();
    final target = ProxyLatency.target(entries, name);
    final canSelect =
        const {'Selector', 'Fallback', 'URLTest'}.contains(current['type']);
    return Semantics(
        selected: selected,
        child: Material(
            color: scheme.surfaceContainerHigh,
            shape: RoundedRectangleBorder(
                borderRadius: AppControlLayout.buttonRadius,
                side: selected
                    ? BorderSide(color: scheme.primary)
                    : BorderSide.none),
            clipBehavior: Clip.antiAlias,
            child: AppInkWell(
                onTap: busy || selected || !canSelect
                    ? null
                    : () => _run(() async {
                          await api.selectProxy(group, name);
                          if (mounted) await _load();
                        }),
                child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 10, 4, 0),
                    child: Stack(children: [
                      Align(
                          alignment: Alignment.topLeft,
                          child: SizedBox(
                              width: math.min(width * 2 / 3, width - 42),
                              child: Row(
                                children: [
                                  if (groupIcon != null) groupIcon,
                                  if (flag != null)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 4),
                                      child: ExcludeSemantics(
                                        child: GroupIcons.emojiText(flag,
                                            size: 15),
                                      ),
                                    ),
                                  Expanded(
                                      child: AdaptiveMarqueeText(
                                    title,
                                    startDelay: const Duration(seconds: 1),
                                    style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600),
                                  )),
                                ],
                              ))),
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: SizedBox(
                          height: 48,
                          child: Row(
                            children: [
                              Expanded(
                                  child: Text(
                                _description(node),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 11,
                                    color: scheme.onSurfaceVariant),
                              )),
                              if (target != null) _reading(target),
                            ],
                          ),
                        ),
                      ),
                      if (selected)
                        Positioned(
                            top: 0,
                            right: 4,
                            child: CircleAvatar(
                                radius: 10,
                                backgroundColor: scheme.primary,
                                child: Icon(Icons.check_rounded,
                                    size: 15, color: scheme.onPrimary))),
                    ])))));
  }

  Widget _header(
      String group, bool open, int selected, int columns, double height) {
    final scheme = Theme.of(context).colorScheme;
    final item = entries[group];
    final current = item['now'] as String? ?? '';
    final target = ProxyLatency.target(entries, current);
    final selectedDelay = target == null ? 0 : (delays[target] ?? 0);
    final (title, emoji) = GroupIcons.label(_name(group));
    return SliverToBoxAdapter(child: Builder(builder: (header) {
      void locate() {
        final box = header.findRenderObject()!;
        final top =
            RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset;
        final offset = (selected ~/ columns) * (height + 8);
        scroll.animateTo(
            (top + offset).clamp(0.0, scroll.position.maxScrollExtent),
            duration: duration,
            curve: Curves.easeOutCubic);
      }

      final actions = [
        if (open && selected >= 0)
          AppIconButton(
              tooltip: tr('定位当前节点'),
              icon: const Icon(Icons.my_location_rounded, size: 18),
              onPressed: locate),
        if ((subscriptions || open) &&
            (item['all'] as List)
                .whereType<String>()
                .any((id) => ProxyLatency.target(entries, id) != null))
          AppIconButton(
              tooltip: tr('整组测速'),
              icon: const Icon(Icons.bolt_rounded, size: 22),
              loading: testingGroups.contains(group),
              onPressed: () => _test(group, group: true)),
        if (subscriptions && item['type'] == 'HTTP')
          AppIconButton(
            tooltip: tr('更新订阅'),
            icon: const Icon(Icons.sync_rounded),
            loading: _updatingProvider == group,
            onPressed: busy ? null : () => _updateProvider(group),
          ),
      ];
      const inset = EdgeInsets.symmetric(horizontal: 6, vertical: 10);
      return Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: Stack(children: [
            AppInkWell(
                onTap: () {
                  setState(() {
                    if (!expanded.remove(group)) {
                      expanded.add(group);
                    }
                  });
                },
                child: Padding(
                    padding: inset,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(children: [
                          Padding(
                              padding: EdgeInsets.symmetric(
                                  horizontal: subscriptions ? 5 : 9,
                                  vertical: 9),
                              child: SizedBox.square(
                                  dimension: 30,
                                  child: GroupIcons.image(
                                      icons[_name(group)]?['icon'] ??
                                          (item['icon'] is String
                                              ? item['icon']
                                              : null),
                                      Center(
                                          child: emoji == null
                                              ? Icon(Icons.hub_outlined,
                                                  color: scheme.primary,
                                                  size: 23)
                                              : GroupIcons.emojiText(emoji,
                                                  size: 22))))),
                          const SizedBox(width: 4),
                          Expanded(
                              child: subscriptions
                                  ? _providerTitle(title, item)
                                  : Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                          if (title.isNotEmpty)
                                            Text(title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: 15)),
                                          if (current.isNotEmpty)
                                            Padding(
                                                padding: const EdgeInsets.only(
                                                    top: 4),
                                                child: Text.rich(
                                                    GroupIcons.path([current],
                                                        overrides: icons,
                                                        catalog: entries),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                        fontSize: 12,
                                                        color: scheme
                                                            .onSurfaceVariant)))
                                        ])),
                          if (actions.isNotEmpty)
                            SizedBox(
                                width: AppControlLayout.touchTarget *
                                    actions.length),
                          if (!open && selectedDelay > 0)
                            Text('$selectedDelay ms',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: delays.color(context, selectedDelay),
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ],
                                )),
                          if (!subscriptions && !open && item['type'] is String)
                            _typeBadge(item['type']),
                          AnimatedRotation(
                              turns: open ? 0.25 : 0,
                              duration: duration,
                              curve: Curves.easeInOutCubic,
                              child: const Icon(Icons.chevron_right_rounded,
                                  size: AppControlLayout.icon)),
                        ]),
                        if (subscriptions) _providerDetails(item),
                      ],
                    ))),
            // Keep disabled and spinning actions out of the card's tap area.
            if (actions.isNotEmpty)
              PositionedDirectional(
                top: inset.top,
                end: inset.right + AppControlLayout.icon,
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  child: Row(children: [
                    for (final action in actions)
                      SizedBox.square(
                          dimension: AppControlLayout.touchTarget,
                          child: action),
                  ]),
                ),
              ),
          ]));
    }));
  }

  Widget _typeBadge(String type) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(left: 6, right: 4),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      constraints:
          BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .30),
      decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(6)),
      child: Text(type,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
    );
  }

  Widget _providerTitle(String title, Map item) {
    final members = item['all'] as List;
    final available = members.whereType<String>().where((id) {
      final node = providerCatalog[id] as Map?;
      final delay = delays[id];
      return delay != null ? delay > 0 : node?['alive'] == true;
    }).length;
    final countLabel = tr('{available}/{total} 个节点可用')
        .replaceAll('{available}', '$available')
        .replaceAll('{total}', '${members.length}');
    return LayoutBuilder(builder: (context, bounds) {
      // Leave room for the scrolling name even with large text or counts.
      final reserved =
          title.isEmpty ? 0.0 : math.min(40.0, bounds.maxWidth / 3);
      return Row(children: [
        if (title.isNotEmpty)
          Flexible(
            child: Semantics(
              label: title,
              excludeSemantics: true,
              child: AdaptiveMarqueeText(title,
                  startDelay: const Duration(seconds: 1),
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600)),
            ),
          ),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: bounds.maxWidth - reserved),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (item['type'] case final String type when type.isNotEmpty)
                _typeBadge(type)
              else
                const SizedBox(width: 6),
              Text('$available/${members.length}',
                  semanticsLabel: countLabel,
                  style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()])),
            ]),
          ),
        ),
      ]);
    });
  }

  Widget _providerDetails(Map item) {
    final scheme = Theme.of(context).colorScheme;
    final localizations = MaterialLocalizations.of(context);
    final traffic = item['traffic'] as ProviderTraffic?;
    final lastUpdate = (item['updatedAt'] as DateTime?)?.toLocal();
    final time = lastUpdate != null && lastUpdate.year > 1
        ? '${localizations.formatCompactDate(lastUpdate)} ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(lastUpdate), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}'
        : null;
    final quota = traffic != null && traffic.total > 0
        ? (traffic.used / traffic.total).clamp(0.0, 1.0)
        : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(9, 4, 9, 1),
      child: DefaultTextStyle(
        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (quota != null) ...[
              LinearProgressIndicator(
                value: quota,
                minHeight: 5,
                borderRadius: BorderRadius.circular(4),
                backgroundColor: scheme.surfaceContainerHighest,
              ),
              const SizedBox(height: 5),
            ],
            if (traffic != null)
              Text(traffic.total > 0
                  ? '${TrafficFormatter.formatBytes(traffic.used)} / ${TrafficFormatter.formatBytes(traffic.total)}'
                  : TrafficFormatter.formatBytes(traffic.used)),
            Text(time == null
                ? tr('无更新时间')
                : tr('更新于 {time}').replaceAll('{time}', time)),
          ],
        ),
      ),
    );
  }

  Widget _nodeRows(String group, bool open, List<String> nodes, int columns,
      double width, double height) {
    final rows = (nodes.length / columns).ceil();
    return TweenAnimationBuilder<double>(
        tween: Tween(end: open ? 1 : 0),
        duration: duration,
        curve: Curves.easeInOutCubic,
        builder: (_, value, __) {
          // Reveal only the leading rows and clip the moving edge.
          final visible = rows * value;
          return SliverList.builder(
              itemCount: visible.ceil(),
              itemBuilder: (_, row) {
                final fraction = (visible - row).clamp(0.0, 1.0);
                return ClipRect(
                    child: Align(
                        alignment: Alignment.topCenter,
                        heightFactor: fraction,
                        child: IgnorePointer(
                            ignoring: !open || fraction < 1,
                            child: Padding(
                                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                                child: SizedBox(
                                    height: height,
                                    child: Row(children: [
                                      for (var col = 0;
                                          col < columns;
                                          col++) ...[
                                        if (col != 0) const SizedBox(width: 8),
                                        Expanded(
                                            child: row * columns + col <
                                                    nodes.length
                                                ? _node(
                                                    group,
                                                    nodes[row * columns + col],
                                                    width)
                                                : const SizedBox.shrink())
                                      ]
                                    ]))))));
              });
        });
  }

  Future<void> _editGroupIcons() async {
    if (_editingIcons || !valid || groups.isEmpty) return;
    _editingIcons = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || !valid) return;
      final overrides = GroupIcons.read(prefs, device);
      await AppPopup.sheet<void>(
        context: context,
        builder: (_) => GroupIconSheet(
          groups: List.unmodifiable(groups),
          overrides: overrides,
          onApply: _saveGroupIcons,
        ),
      );
    } finally {
      _editingIcons = false;
    }
  }

  Future<Map<String, Map<String, dynamic>>> _saveGroupIcons(
      Map<String, String?> changes) async {
    if (!valid) throw StateError('Device changed');
    final saved = await GroupIcons.mergeOverrides(
      device: device,
      generation: generation,
      changes: changes,
    );
    if (valid) {
      setState(() => icons = saved);
      unawaited(WebPanelSync.instance.reloadAllWebViews());
    }
    return saved;
  }

  Widget _groupList() {
    final waitingForOrder = subscriptions && _readingProviderOrder;
    final scale = MediaQuery.textScalerOf(context).scale(15) / 15;
    final height = 62 + 28 * scale;
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, bounds) {
      final columns = ((bounds.maxWidth - 36) / (134 * scale.clamp(1, 2)))
          .floor()
          .clamp(1, 6);
      final width = (bounds.maxWidth - 40 - 8 * (columns - 1)) / columns;
      final slivers = <Widget>[];
      for (final group in waitingForOrder ? const <String>[] : visibleGroups) {
        final item = entries[group];
        if (query.isNotEmpty &&
            !GroupIcons.label(_name(group)).$1.toLowerCase().contains(query)) {
          continue;
        }
        final current = item['now'] as String? ?? '';
        final open = expanded.contains(group);
        final nodes = item['all'] as List<String>;
        final selected =
            open && current.isNotEmpty ? nodes.indexOf(current) : -1;

        slivers.add(SliverPadding(
            key: ValueKey(group),
            padding: const EdgeInsets.only(top: 10),
            sliver: DecoratedSliver(
                decoration: BoxDecoration(
                    color: scheme.surface,
                    borderRadius: AppControlLayout.groupRadius),
                sliver: SliverMainAxisGroup(slivers: [
                  _header(group, open, selected, columns, height),
                  _nodeRows(group, open, nodes, columns, width, height)
                ]))));
      }
      return CustomScrollView(
          controller: scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            PanelToolbar.floatingSearch(context,
                child: Row(children: [
                  Expanded(
                    child: PanelSearchField(
                      active: widget.active,
                      controller: search,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: tr(subscriptions ? '搜索订阅组' : '搜索节点组'),
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: query.isEmpty
                            ? null
                            : AppIconButton(
                                tooltip: tr('清空'),
                                icon: const Icon(Icons.close),
                                onPressed: () {
                                  search.clear();
                                  setState(() => query = '');
                                },
                              ),
                      ),
                      onChanged: (value) =>
                          setState(() => query = value.trim().toLowerCase()),
                    ),
                  ),
                  if (!subscriptions) ...[
                    const SizedBox(width: 6),
                    AppIconButton(
                      tooltip: tr('代理组图标'),
                      icon: const Icon(Icons.image_outlined, size: 22),
                      onPressed: groups.isEmpty ? null : _editGroupIcons,
                    ),
                  ],
                ])),
            if (waitingForOrder)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                ),
              )
            else if (slivers.isEmpty)
              SliverToBoxAdapter(
                  child: Center(
                      child: Text(tr(query.isNotEmpty
                          ? (subscriptions ? '没有匹配的订阅' : '没有匹配的代理组')
                          : (subscriptions ? '暂无订阅' : '暂无代理组'))))),
            SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                sliver: SliverMainAxisGroup(slivers: slivers)),
            SliverToBoxAdapter(
                child: SizedBox(
                    height:
                        AdaptiveScrollPadding.page(context, bottom: 14).bottom))
          ]);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
        appBar: AppBar(
            scrolledUnderElevation: 0,
            centerTitle: true,
            automaticallyImplyLeading: false,
            title: RepaintBoundary(
              child: ValueListenableBuilder<int>(
                valueListenable: _selectedTab,
                builder: (_, index, __) => _ProxyTitles(
                  selected: index,
                  onSelect: _switchTab,
                ),
              ),
            )),
        body: SafeArea(
          bottom: false,
          child: ValueListenableBuilder<int>(
            valueListenable: _selectedTab,
            builder: (_, index, __) => Column(children: [
              if (failed || (index == 1 && _providersFailed && !busy))
                AppActionButton(
                    variant: AppButtonVariant.text,
                    onPressed: () => _run(_load),
                    child: Text(tr('重试'))),
              Expanded(
                key: const ValueKey('proxy-content'),
                child: _groupList(),
              ),
            ]),
          ),
        ));
  }
}

class _ProxyTitles extends StatelessWidget {
  const _ProxyTitles({
    required this.selected,
    required this.onSelect,
  });

  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style =
        DefaultTextStyle.of(context).style.merge(AppControlLayout.pageTitle);
    final labels = [tr('节点'), tr('订阅')];
    final labelWidth = labels
        .map((label) => TextPainter.computeWidth(
              text: TextSpan(text: label, style: style),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
            ))
        .reduce(math.max);
    return SizedBox(
      width: math.max(64.0, labelWidth + 20) * labels.length,
      height: AppControlLayout.touchTarget,
      child: SlidingSelector(
        count: labels.length,
        selected: selected,
        onSelect: onSelect,
        elasticIndicator: true,
        activeColor: style.color ?? scheme.onSurface,
        inactiveColor: scheme.onSurfaceVariant,
        indicatorBuilder: (_) => Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              key: const ValueKey('proxy-title-indicator'),
              width: 22,
              height: 3,
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
        itemBuilder: (index, color, _) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 9),
          child: Center(
            child: AdaptiveSingleLineText(labels[index],
                style: style.copyWith(color: color)),
          ),
        ),
      ),
    );
  }
}
