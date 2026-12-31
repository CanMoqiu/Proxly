import 'dashboard_card_titles.dart';
import 'package:flutter/material.dart';
import '../../l10n/app_locale.dart';
import '../../theme/app_theme.dart';
import '../adaptive_ui.dart';
import '../sliding_selector.dart';
import '../../services/openclash_quick_settings_service.dart';
import '../../services/router_tool.dart';
import 'dashboard_button_style.dart';

class OpenClashQuickSettingsCard extends StatelessWidget {
  final OpenClashQuickSettings? settings;
  final RouterTool routerTool;
  final bool readFailed;
  final bool busy;
  final Color cardBg;
  final Color cardBorder;
  final Color textColor;
  final Color hintColor;
  final ValueChanged<OpenClashBaseMode> onBaseModeChanged;
  final ValueChanged<OpenClashRunVariant> onRunVariantChanged;
  final ValueChanged<OpenClashProxyMode> onProxyModeChanged;
  final ValueChanged<OpenClashAreaBypass> onAreaBypassChanged;
  final ValueChanged<bool> onSnifferChanged;
  final ValueChanged<bool> onDnsProxyChanged;
  final ValueChanged<bool> onStreamUnlockChanged;

  const OpenClashQuickSettingsCard({
    super.key,
    required this.settings,
    this.routerTool = RouterTool.openClash,
    this.readFailed = false,
    required this.busy,
    required this.cardBg,
    required this.cardBorder,
    required this.textColor,
    required this.hintColor,
    required this.onBaseModeChanged,
    required this.onRunVariantChanged,
    required this.onProxyModeChanged,
    required this.onAreaBypassChanged,
    required this.onSnifferChanged,
    required this.onDnsProxyChanged,
    required this.onStreamUnlockChanged,
  });

  @override
  Widget build(BuildContext context) {
    final current = settings;
    final enabled = current != null && !busy && !readFailed;
    bool supports(OpenClashQuickSettingKey key) =>
        current?.supports(key) ??
        switch (routerTool) {
          RouterTool.openClash => true,
          RouterTool.nikki => key != OpenClashQuickSettingKey.streamUnlock,
          RouterTool.generic => key == OpenClashQuickSettingKey.proxyMode,
          RouterTool.singBox || RouterTool.passWall => false,
        };
    bool hasFollowing(OpenClashQuickSettingKey key) =>
        OpenClashQuickSettingKey.values.skip(key.index + 1).any(supports);
    final effectiveTool = current?.routerTool ?? routerTool;
    final compatibilityLabel = effectiveTool == RouterTool.nikki
        ? 'Redirect + TPROXY'
        : current?.baseMode == OpenClashBaseMode.fakeIp
            ? tr('增强')
            : tr('兼容');
    final runModeSupported = current?.baseMode != OpenClashBaseMode.unknown &&
        current?.runVariant != null;

    String? streamNotice;
    if (current != null && !current.streamUnlockSupported) {
      streamNotice = tr(current.routerTool == RouterTool.openClash
          ? '当前 OpenClash 未提供流媒体解锁组件'
          : '当前代理软件尚不支持此功能');
    } else if (current != null && !current.routerSelfProxyEnabled) {
      streamNotice = tr('需要先在 OpenClash 中启用路由器本机代理');
    } else if (current != null &&
        current.proxyMode != OpenClashProxyMode.rule) {
      streamNotice = tr('仅支持规则代理模式');
    }

    return Container(
      decoration: AppControlLayout.group(cardBg),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AdaptiveSingleLineText(
            dashboardCardTitle(DashboardCardId.quickSettings),
            alignment: Alignment.centerLeft,
            textAlign: TextAlign.left,
            style: AppControlLayout.heading.copyWith(color: textColor),
          ),
          const SizedBox(height: 16),
          if (readFailed) ...[
            Text(
              tr('快捷设置暂时无法刷新，请检查软路由连接和 SSH 设置。'),
              style: TextStyle(fontSize: 12, color: hintColor),
            ),
            const SizedBox(height: 12),
          ],
          if (supports(OpenClashQuickSettingKey.baseMode) ||
              supports(OpenClashQuickSettingKey.runVariant)) ...[
            if (supports(OpenClashQuickSettingKey.baseMode))
              _QuickChoiceGroup<OpenClashBaseMode>(
                labels: const ['Fake-IP', 'Redir-Host'],
                values: const [
                  OpenClashBaseMode.fakeIp,
                  OpenClashBaseMode.redirHost
                ],
                selected: current?.baseMode,
                enabled: enabled &&
                    runModeSupported &&
                    supports(OpenClashQuickSettingKey.baseMode),
                valueKeyPrefix: 'quick_setting_base',
                onSelected: onBaseModeChanged,
              ),
            if (supports(OpenClashQuickSettingKey.baseMode) &&
                supports(OpenClashQuickSettingKey.runVariant))
              const SizedBox(height: 16),
            if (supports(OpenClashQuickSettingKey.runVariant))
              _QuickSettingsSection(
                title: tr('运行模式'),
                textColor: textColor,
                child: _QuickChoiceGroup<OpenClashRunVariant>(
                  labels: [compatibilityLabel, 'TUN', tr('混合')],
                  values: OpenClashRunVariant.values,
                  selected: current?.runVariant,
                  enabled: enabled &&
                      runModeSupported &&
                      supports(OpenClashQuickSettingKey.runVariant),
                  valueKeyPrefix: 'quick_setting_run',
                  onSelected: onRunVariantChanged,
                ),
              ),
            if (hasFollowing(OpenClashQuickSettingKey.runVariant))
              Divider(height: 24, color: cardBorder),
          ],
          if (supports(OpenClashQuickSettingKey.proxyMode)) ...[
            _QuickSettingsSection(
              title: tr('代理模式'),
              textColor: textColor,
              child: _QuickChoiceGroup<OpenClashProxyMode>(
                labels: [tr('规则'), tr('全局'), tr('直连')],
                values: OpenClashProxyMode.values,
                selected: current?.proxyMode,
                enabled:
                    enabled && supports(OpenClashQuickSettingKey.proxyMode),
                valueKeyPrefix: 'quick_setting_proxy',
                onSelected: onProxyModeChanged,
              ),
            ),
            if (hasFollowing(OpenClashQuickSettingKey.proxyMode))
              Divider(height: 24, color: cardBorder),
          ],
          if (supports(OpenClashQuickSettingKey.areaBypass)) ...[
            _QuickSettingsSection(
              title: tr('区域绕过'),
              notice: effectiveTool == RouterTool.nikki &&
                      current != null &&
                      current.areaBypass == null
                  ? tr('当前 IPv4/IPv6 绕过设置不同，选择后将统一设置')
                  : null,
              textColor: textColor,
              child: _QuickChoiceGroup<OpenClashAreaBypass>(
                labels: [
                  tr('大陆'),
                  if (effectiveTool != RouterTool.nikki) tr('海外'),
                  tr('停用')
                ],
                values: [
                  OpenClashAreaBypass.mainland,
                  if (effectiveTool != RouterTool.nikki)
                    OpenClashAreaBypass.overseas,
                  OpenClashAreaBypass.disabled,
                ],
                selected: current?.areaBypass,
                enabled:
                    enabled && supports(OpenClashQuickSettingKey.areaBypass),
                valueKeyPrefix: 'quick_setting_area',
                onSelected: onAreaBypassChanged,
              ),
            ),
            if (hasFollowing(OpenClashQuickSettingKey.areaBypass))
              Divider(height: 24, color: cardBorder),
          ],
          if (supports(OpenClashQuickSettingKey.sniffer)) ...[
            _QuickSwitchRow(
              key: const ValueKey('quick_setting_sniffer'),
              title: tr('域名嗅探'),
              value: current?.snifferEnabled ?? false,
              enabled: enabled && supports(OpenClashQuickSettingKey.sniffer),
              textColor: textColor,
              onChanged: onSnifferChanged,
            ),
            if (hasFollowing(OpenClashQuickSettingKey.sniffer))
              Divider(height: 16, color: cardBorder),
          ],
          if (supports(OpenClashQuickSettingKey.dnsProxy)) ...[
            _QuickSwitchRow(
              key: const ValueKey('quick_setting_dns_proxy'),
              title:
                  tr(effectiveTool == RouterTool.nikki ? 'DNS 遵循规则' : 'DNS 代理'),
              value: current?.dnsProxyEnabled ?? false,
              enabled: enabled && supports(OpenClashQuickSettingKey.dnsProxy),
              textColor: textColor,
              onChanged: onDnsProxyChanged,
            ),
            if (hasFollowing(OpenClashQuickSettingKey.dnsProxy))
              Divider(height: 16, color: cardBorder),
          ],
          if (supports(OpenClashQuickSettingKey.streamUnlock)) ...[
            _QuickSwitchRow(
              key: const ValueKey('quick_setting_stream_unlock'),
              title: tr('流媒体解锁'),
              notice: streamNotice,
              value: current?.streamUnlockEnabled ?? false,
              enabled:
                  enabled && supports(OpenClashQuickSettingKey.streamUnlock),
              textColor: textColor,
              onChanged: onStreamUnlockChanged,
            ),
          ],
        ],
      ),
    );
  }
}

class _QuickSettingsSection extends StatelessWidget {
  final String title;
  final String? notice;
  final Color textColor;
  final Widget child;

  const _QuickSettingsSection({
    required this.title,
    this.notice,
    required this.textColor,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _QuickSettingHeading(
            title: title, notice: notice, textColor: textColor),
        const SizedBox(height: 12),
        child,
      ],
    );
  }
}

class _QuickChoiceGroup<T> extends StatelessWidget {
  final List<String> labels;
  final List<T> values;
  final T? selected;
  final bool enabled;
  final String valueKeyPrefix;
  final ValueChanged<T> onSelected;

  const _QuickChoiceGroup({
    required this.labels,
    required this.values,
    required this.selected,
    required this.enabled,
    required this.valueKeyPrefix,
    required this.onSelected,
  }) : assert(labels.length == values.length);

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final scheme = Theme.of(context).colorScheme;
    final index = values.indexWhere((value) => value == selected);
    return Container(
      key: ValueKey('${valueKeyPrefix}_group'),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: palette.inputBackground,
        borderRadius:
            BorderRadius.circular(DashboardButtonStyle.cornerRadius + 3),
        border: Border.all(color: palette.border, width: 0.5),
      ),
      child: AdaptiveOptionGroup(
        labels: labels,
        spacing: 0,
        reservedItemWidth: DashboardButtonStyle.padding.horizontal + 2,
        horizontalBuilder: index < 0
            ? null
            : (context) => SizedBox(
                  height: DashboardButtonStyle.minimumHeight,
                  child: SlidingSelector(
                    count: values.length,
                    selected: index,
                    enabled: enabled,
                    onSelect: (i) => onSelected(values[i]),
                    activeColor: enabled
                        ? scheme.onPrimaryContainer
                        : palette.textDisabled,
                    inactiveColor:
                        enabled ? palette.textSecondary : palette.textDisabled,
                    indicatorBuilder: (_) => DecoratedBox(
                        key: ValueKey('${valueKeyPrefix}_indicator'),
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: AppControlLayout.buttonRadius,
                          border: Border.all(
                              color: enabled
                                  ? scheme.normalAction.fill
                                  : palette.border,
                              width: 1.2),
                        )),
                    itemBuilder: (i, color, _) => Padding(
                      key: ValueKey('${valueKeyPrefix}_${values[i]}'),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Center(
                          child: AdaptiveSingleLineText(labels[i],
                              style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: i == index
                                      ? FontWeight.w600
                                      : FontWeight.normal,
                                  color: color))),
                    ),
                  ),
                ),
        children: [
          for (var index = 0; index < values.length; index++)
            _QuickChoiceButton(
              key: ValueKey('${valueKeyPrefix}_${values[index]}'),
              label: labels[index],
              selected: selected == values[index],
              enabled: enabled,
              onTap: () => onSelected(values[index]),
            ),
        ],
      ),
    );
  }
}

class _QuickChoiceButton extends StatelessWidget {
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  const _QuickChoiceButton({
    super.key,
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AdaptiveSelectionButton(
      label: label,
      selected: selected,
      enabled: enabled,
      onTap: onTap,
      minimumHeight: DashboardButtonStyle.minimumHeight,
      cornerRadius: DashboardButtonStyle.cornerRadius,
      showUnselectedBorder: false,
      padding: DashboardButtonStyle.padding,
    );
  }
}

class _QuickSwitchRow extends StatelessWidget {
  final String title;
  final String? notice;
  final bool value;
  final bool enabled;
  final Color textColor;
  final ValueChanged<bool> onChanged;

  const _QuickSwitchRow({
    super.key,
    required this.title,
    this.notice,
    required this.value,
    required this.enabled,
    required this.textColor,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _QuickSettingHeading(
              title: title, notice: notice, textColor: textColor),
        ),
        const SizedBox(width: 12),
        Switch(
          value: value,
          onChanged: enabled ? onChanged : null,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ],
    );
  }
}

class _QuickSettingHeading extends StatelessWidget {
  const _QuickSettingHeading({
    required this.title,
    required this.notice,
    required this.textColor,
  });

  final String title;
  final String? notice;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    final titleText = Text(
      title,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: textColor,
      ),
    );
    final message = notice;
    if (message == null) return titleText;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        titleText,
        const SizedBox(height: 4),
        Text(
          message,
          style: TextStyle(
            fontSize: 11,
            color: AppPalette.of(context).textSecondary,
          ),
        ),
      ],
    );
  }
}
