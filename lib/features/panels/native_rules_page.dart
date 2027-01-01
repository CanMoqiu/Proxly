import 'package:flutter/foundation.dart' show compute;
import '../../services/zashboard_settings_import_service.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_locale.dart';
import '../../services/clash_service.dart';
import '../../services/connection_settings_store.dart';
import '../../theme/app_theme.dart';
import '../../widgets/adaptive_ui.dart';
import '../../widgets/app_buttons.dart';
import '../../widgets/app_popup.dart';
import '../../widgets/app_feedback.dart';
import 'panel_selector.dart';
import 'proxy_latency.dart';
import 'group_icons.dart';

enum _RulesTab { rules, providers }

class NativeRulesPage extends StatefulWidget {
  const NativeRulesPage({super.key, this.service});

  final ClashService? service;

  @override
  State<NativeRulesPage> createState() => _NativeRulesPageState();
}

class _NativeRulesPageState extends State<NativeRulesPage> {
  final _store = ConnectionSettingsStore.instance;
  final _search = TextEditingController();
  var _tab = _RulesTab.rules;
  var _rules = const <ClashRule>[];
  var _providers = const <ClashRuleProvider>[];
  final _latency = ProxyLatency();
  bool _showNow = true, _showLatency = true;
  static const _showNowKey = ZashboardSettingsImportService.showNow;
  static const _showLatencyKey = ZashboardSettingsImportService.showDelay;
  Map<String, int?> _sizes = {};
  Map<String, Map<String, dynamic>> _groupOverrides = const {};
  Map<String, dynamic> _groupCatalog = const {};
  String? _rulesError;
  String? _providersError;
  bool _loadingRules = true;
  bool _loadingProviders = true;
  String? _updating;
  bool get _busy => _loadingRules || _loadingProviders || _updating != null;
  int _request = 0;
  late int _generation;

  ClashService get _api => widget.service ?? ClashService.instance;

  @override
  void initState() {
    super.initState();
    _generation = _store.deviceGeneration;
    _store.addListener(_deviceChanged);
    unawaited(_loadDisplaySettings());
    _refresh();
  }

  @override
  void dispose() {
    _store.removeListener(_deviceChanged);
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _deviceChanged() {
    if (_generation == _store.deviceGeneration) return;
    _generation = _store.deviceGeneration;
    _rules = const [];
    _providers = const [];
    _groupOverrides = const {};
    _groupCatalog = const {};
    _tab = _RulesTab.rules;
    _search.clear();
    _scheduleSearch();
    _sizes = {};
    _updating = null;
    unawaited(_loadDisplaySettings());
    _refresh();
  }

  bool _current(int request) =>
      mounted && request == _request && _generation == _store.deviceGeneration;

  bool _unsupported(Object error) =>
      error is ClashControllerException &&
      const {404, 405, 501}.contains(error.statusCode);

  Future<void> _updateProvider(String name) async {
    if (_busy) return;
    final request = _request;
    setState(() => _updating = name);
    var success = true;
    try {
      await _api.updateRuleProvider(name);
    } catch (_) {
      success = false;
    }
    if (!mounted || !_current(request)) return;
    _updating = null;
    _refresh();
    AppFeedback.showSnackBar(
        context, "${tr(success ? '规则提供者已更新' : '规则提供者更新失败')} · $name",
        tone: success ? AppFeedbackTone.success : AppFeedbackTone.error);
  }

  void _refresh() {
    final request = ++_request;
    setState(() {
      _loadingRules = true;
      _loadingProviders = true;
      _rulesError = null;
      _providersError = null;
    });
    unawaited(_loadRules(request));
    unawaited(_loadProviders(request));
    unawaited(_loadIcons(request));
  }

  Future<void> _loadIcons(int request) async {
    final device = _store.activeDevice?.id;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_current(request)) return;
      setState(() => _groupOverrides = GroupIcons.read(prefs, device));
      if (device == null && widget.service == null) return;
      final catalog = await _api.proxyCatalog();
      if (_current(request)) {
        setState(() {
          _groupCatalog = catalog;
          _latency.reconcile(catalog, providers: false);
        });
      }
    } catch (_) {
      // Rule and provider lists stay usable if proxy metadata is unavailable.
    }
  }

  Widget? _policyMarker(String policy) => GroupIcons.marker(
        policy,
        overrides: _groupOverrides,
        catalog: _groupCatalog,
      );

  Future<void> _loadRules(int request) async {
    try {
      final rules = await _api.rules();
      if (!_current(request)) return;
      setState(() {
        _rules = rules;
        _scheduleSearch();
        _loadingRules = false;
      });
    } catch (error) {
      if (!_current(request)) return;
      setState(() {
        _loadingRules = false;
        _rulesError = _unsupported(error) ? '控制器不支持读取规则' : '读取规则失败';
      });
    }
  }

  Future<void> _loadProviders(int request) async {
    try {
      final providers = await _api.ruleProviders();
      if (!_current(request)) return;
      setState(() {
        _providers = providers;
        _scheduleSearch();
        _sizes = {for (final p in providers) p.name: p.count};
        _loadingProviders = false;
        if (providers.isEmpty) _tab = _RulesTab.rules;
      });
    } catch (error) {
      if (!_current(request)) return;
      setState(() {
        _loadingProviders = false;
        if (_unsupported(error)) {
          _providers = const [];
          _sizes = {};
          _scheduleSearch();
          _tab = _RulesTab.rules;
        } else {
          _providersError = '读取规则提供者失败';
        }
      });
    }
  }

  Future<void> _loadDisplaySettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final id = _store.activeDevice?.id;
      final display = ZashboardSettingsImportService.display(prefs, id);
      _latency.configure(prefs, id);
      setState(() {
        _showNow = display[_showNowKey] == 'true';
        _showLatency = display[_showLatencyKey] == 'true';
      });
    } catch (_) {
      // The page remains readable with its display defaults.
    }
  }

  void _settings() {
    final device = _store.activeDevice?.id;
    final generation = _generation;
    AppPopup.dialog<void>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (context, redraw) {
          Future<void> save(
            Future<bool> Function(SharedPreferences) persist,
            VoidCallback apply,
          ) async {
            if (!mounted) return;
            setState(apply);
            redraw(() {});
            try {
              final preferences = await SharedPreferences.getInstance();
              if (!await persist(preferences)) {
                throw StateError('Cannot save rules display settings');
              }
            } catch (_) {
              if (mounted) {
                await _loadDisplaySettings();
                if (!mounted) return;
                if (context.mounted) redraw(() {});
                AppFeedback.showSnackBar(this.context, tr('保存设置失败，请重试'),
                    tone: AppFeedbackTone.error);
              }
            }
          }

          return AppDialog(
            title: Text(tr('规则设置')),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Expanded(child: Text(tr('显示选中节点'))),
                Switch(
                    value: _showNow,
                    onChanged: (value) => save(
                        (prefs) => ZashboardSettingsImportService.saveRule(
                            prefs, device, generation, _showNowKey, value),
                        () => _showNow = value)),
              ]),
              Row(children: [
                Expanded(child: Text(tr('显示延迟数值'))),
                Switch(
                    value: _showLatency,
                    onChanged: (value) => save(
                        (prefs) => ZashboardSettingsImportService.saveRule(
                            prefs, device, generation, _showLatencyKey, value),
                        () => _showLatency = value)),
              ]),
            ]),
            actions: [
              AppActionButton(
                variant: AppButtonVariant.text,
                onPressed: () => AppPopup.close(context),
                child: Text(tr('完成')),
              ),
            ],
          );
        },
      ),
    );
  }

  Timer? _debounce;
  int _searchRevision = 0;
  var _highlights = const <RegExp>[];
  var _matchedRules = const <ClashRule>[];
  var _matchedProviders = const <ClashRuleProvider>[];
  bool _searching = false;

  static List<RegExp> _patterns(String query) {
    if (query.isEmpty) return const [];
    try {
      return [
        for (final token in query.split(RegExp(r'\s+')))
          RegExp(token, caseSensitive: false)
      ];
    } on FormatException {
      return [RegExp(RegExp.escape(query), caseSensitive: false)];
    }
  }

  static (List<ClashRule>, List<ClashRuleProvider>) _match(
      (String, List<ClashRule>, List<ClashRuleProvider>) data) {
    final (query, rules, providers) = data;
    final patterns = _patterns(query);
    bool matches(String a, String b, String c) =>
        patterns.every((p) => p.hasMatch(a) || p.hasMatch(b) || p.hasMatch(c));
    return (
      rules.where((r) => matches(r.type, r.payload, r.policy)).toList(),
      providers.where((p) => matches(p.name, p.behavior, p.vehicle)).toList()
    );
  }

  void _scheduleSearch() {
    _debounce?.cancel();
    final revision = ++_searchRevision;
    final text = _search.text.trim();
    final data = (text, _rules, _providers);
    _searching = false;
    if (text.isEmpty) {
      _highlights = const [];
      _matchedRules = _rules;
      _matchedProviders = _providers;
      return;
    }
    void accept((List<ClashRule>, List<ClashRuleProvider>) result) {
      _matchedRules = result.$1;
      _matchedProviders = result.$2;
      _highlights = _patterns(text);
      _searching = false;
    }

    if (_rules.length + _providers.length < 1500) {
      accept(_match(data));
      return;
    }
    _searching = true;
    _debounce = Timer(const Duration(milliseconds: 150), () async {
      try {
        final result = await compute(_match, data, debugLabel: 'rule search');
        if (mounted && revision == _searchRevision) {
          setState(() => accept(result));
        }
      } catch (_) {
        if (!mounted || revision != _searchRevision) return;
        setState(() => _searching = false);
        AppFeedback.showSnackBar(context, tr('操作失败，请重试'),
            tone: AppFeedbackTone.error);
      }
    });
  }

  Widget _highlight(String value, List<RegExp> patterns, TextStyle style,
      {bool truncate = false}) {
    final matches = [
      for (final p in patterns)
        ...p.allMatches(value).where((m) => m.end > m.start)
    ]..sort((a, b) => a.start.compareTo(b.start));
    final spans = <TextSpan>[];
    var start = 0;
    for (final m in matches) {
      if (m.end <= start) continue;
      if (m.start > start) {
        spans.add(TextSpan(text: value.substring(start, m.start)));
      }
      spans.add(TextSpan(
          text: value.substring(m.start < start ? start : m.start, m.end),
          style: TextStyle(
              backgroundColor: Theme.of(context)
                  .colorScheme
                  .primary
                  .withValues(alpha: .2))));
      start = m.end;
    }
    if (spans.isEmpty) {
      return Text(value,
          style: style,
          maxLines: truncate ? 1 : null,
          overflow: truncate ? TextOverflow.ellipsis : null);
    }
    spans.add(TextSpan(text: value.substring(start)));
    return Text.rich(TextSpan(children: spans),
        style: style,
        maxLines: truncate ? 1 : null,
        overflow: truncate ? TextOverflow.ellipsis : null);
  }

  Widget _path(String policy, List<RegExp> patterns) {
    final target = ProxyLatency.target(_groupCatalog, policy);
    final names = [
      policy,
      if (_showNow && target != null && target != policy) target
    ];
    final ms = target == null ? null : _latency[target];
    final scheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 10),
          decoration: BoxDecoration(
              color: scheme.onSurface.withValues(alpha: .045),
              borderRadius: BorderRadius.circular(18)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (final (i, node) in names.indexed) ...[
              if (i > 0)
                Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(Icons.chevron_right,
                        size: 14,
                        color: scheme.onSurface.withValues(alpha: .4))),
              if (_policyMarker(node) case final icon?) icon,
              _highlight(GroupIcons.label(node).$1, patterns,
                  const TextStyle(fontSize: 12, height: 1.65)),
            ],
            if (_showLatency && ms != null && ms > 0)
              Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text('$ms ms',
                      style: TextStyle(
                          fontSize: 12, color: _latency.color(context, ms)))),
          ]),
        ));
  }

  Widget _ruleCard(ClashRule rule, List<RegExp> patterns) {
    final palette = AppPalette.of(context);
    final muted =
        TextStyle(fontSize: 12, color: palette.textSecondary, height: 1.6);
    final size = rule.type == 'RuleSet' ? _sizes[rule.payload] : rule.size;
    return Opacity(
      opacity: rule.disabled ? .5 : 1,
      child: Material(
        color: palette.surface,
        shape: AppControlLayout.groupShape,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 16),
                    child: Text('${rule.position}', style: muted),
                  ),
                  _highlight(rule.type, patterns, muted),
                  if (rule.payload.isNotEmpty) ...[
                    Text(' :  ', style: muted),
                    _highlight(rule.payload, patterns,
                        const TextStyle(fontSize: 14, height: 1.43)),
                  ],
                  if (size != null && size >= 0) Text(' ($size)', style: muted),
                ],
              ),
              if (rule.policy.isNotEmpty) _path(rule.policy, patterns),
            ],
          ),
        ),
      ),
    );
  }

  String _updatedLabel(DateTime? updated) {
    if (updated == null) return tr('无更新时间');
    final age = DateTime.now().difference(updated);
    final time = tr(age.inDays > 0
        ? '${age.inDays}天前'
        : age.inHours > 0
            ? '${age.inHours}小时前'
            : age.inMinutes > 0
                ? '${age.inMinutes}分钟前'
                : '${age.inSeconds.clamp(0, 59)}秒前');
    return tr('更新于 {time}').replaceAll('{time}', time);
  }

  Widget _providerCard(
      ClashRuleProvider provider, int index, List<RegExp> patterns) {
    final palette = AppPalette.of(context);
    final muted = TextStyle(fontSize: 12, color: palette.textSecondary);
    return Material(
        color: palette.surface,
        shape: AppControlLayout.groupShape,
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(spacing: 8, children: [
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Row(spacing: 8, children: [
                      Text('$index', style: muted),
                      Flexible(
                          child: _highlight(provider.name, patterns,
                              const TextStyle(fontSize: 14),
                              truncate: true)),
                      if (provider.count != null)
                        Text("· ${provider.count} ${tr('规则')}", style: muted),
                    ]),
                    const SizedBox(height: 6),
                    _highlight(
                        [provider.behavior, provider.vehicle]
                            .where((v) => v.isNotEmpty)
                            .join(' · '),
                        patterns,
                        muted),
                    const SizedBox(height: 4),
                    Text(_updatedLabel(provider.updatedAt), style: muted),
                  ])),
              if (provider.vehicle.toLowerCase() != 'inline' &&
                  provider.name.isNotEmpty)
                AppIconButton(
                  tooltip: "${tr('更新规则提供者')} · ${provider.name}",
                  icon: const Icon(Icons.sync_rounded),
                  loading: _updating == provider.name,
                  onPressed:
                      _busy ? null : () => _updateProvider(provider.name),
                ),
            ])));
  }

  @override
  Widget build(BuildContext context) {
    final providersTab = _tab == _RulesTab.providers;
    final patterns = _highlights;
    final rules = _matchedRules;
    final providers = _matchedProviders;
    final count = providersTab ? providers.length : rules.length;
    final total = providersTab ? _providers.length : _rules.length;
    final loading =
        _searching || (providersTab ? _loadingProviders : _loadingRules);
    final error = providersTab ? _providersError : _rulesError;
    return Scaffold(
      appBar: AppBar(
          centerTitle: true,
          scrolledUnderElevation: 0,
          title: Text(tr('规则列表'), style: AppControlLayout.pageTitle),
          leading: AppIconButton(
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => Navigator.maybePop(context))),
      body: SafeArea(
        bottom: false,
        child: AdaptiveContent(
          child: Column(
            children: [
              PanelToolbar(
                  child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(spacing: 8, children: [
                        if (_providers.isNotEmpty || _providersError != null)
                          Row(children: [
                            Flexible(
                                child: ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(maxWidth: 300),
                                    child: PanelSelector(
                                        labels: [
                                          tr('规则列表'),
                                          tr('规则提供者')
                                        ],
                                        counts: [
                                          _rules.length,
                                          _providers.length
                                        ],
                                        selected: _tab.index,
                                        onSelected: (i) => setState(() {
                                              _tab = _RulesTab.values[i];
                                            })))),
                          ]),
                        Row(children: [
                          Expanded(
                              child: PanelSearchField(
                                  controller: _search,
                                  onChanged: (_) => setState(_scheduleSearch),
                                  decoration: InputDecoration(
                                      hintText: tr('搜索 | 正则表达式'),
                                      isDense: true,
                                      suffixIcon: _search.text.isEmpty
                                          ? null
                                          : AppIconButton(
                                              tooltip: tr('清空'),
                                              icon: const Icon(
                                                  Icons.close_rounded),
                                              onPressed: () => setState(() {
                                                    _search.clear();
                                                    _scheduleSearch();
                                                  }))))),
                          AppIconButton(
                              tooltip: tr('规则设置'),
                              icon:
                                  const Icon(Icons.handyman_outlined, size: 19),
                              onPressed: _settings),
                        ]),
                      ]))),
              if (loading && count > 0) const LinearProgressIndicator(),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(tr(error)),
                      AppActionButton(
                          variant: AppButtonVariant.text,
                          onPressed: _busy ? null : _refresh,
                          child: Text(tr('重试'))),
                    ],
                  ),
                ),
              Expanded(
                child: count == 0
                    ? Center(
                        child: loading
                            ? const CircularProgressIndicator()
                            : error != null
                                ? const SizedBox.shrink()
                                : Text(tr(providersTab
                                    ? (total == 0 ? '暂无规则提供者' : '没有匹配的规则提供者')
                                    : (total == 0 ? '暂无规则' : '没有匹配的规则'))))
                    : ListView.separated(
                        key: PageStorageKey(_tab),
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: AdaptiveScrollPadding.page(context,
                            left: 12, right: 12, top: 8),
                        itemCount: count,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, index) => providersTab
                            ? _providerCard(
                                providers[index], index + 1, patterns)
                            : _ruleCard(rules[index], patterns),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
