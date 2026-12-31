import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../services/controller_connection_state.dart';
import '../../services/panel_load_monitor.dart';
import '../../services/web_panel_page_probe.dart';
import '../../services/web_panel_service.dart';

/// Each tab owns its own view and recovery flight.
mixin PanelRecovery<T extends StatefulWidget> on State<T> {
  bool needsRecovery = false;
  bool resumePending = false;
  Future<void>? _resuming;
  bool get resuming => _resuming != null;

  PanelLoadMonitor get panelLoad;
  InAppWebViewController? get panelController;
  WebPanelControllerBridge? get panelBridge;
  bool get panelReady;
  Future<void> restartLocalServer();

  Future<void> recoverPanel() async {
    if (ControllerConnectionState.instance.phase ==
        ControllerConnectionPhase.restarting) {
      return;
    }
    try {
      await restartLocalServer();
      if (mounted &&
          panelBridge?.isCurrentConnection == false &&
          ControllerConnectionState.instance.phase !=
              ControllerConnectionPhase.restarting) {
        await restartLocalServer();
      }
    } catch (_) {
      // The load monitor presents the failure and a retry button.
    }
  }

  Future<void> resumePanel() =>
      _resuming ??= _checkResumedPanel().whenComplete(() => _resuming = null);

  Future<void> _checkResumedPanel() async {
    if (!resumePending && !needsRecovery) return;
    resumePending = false;
    final controller = panelController;
    final bridge = panelBridge;
    if (panelLoad.error == null &&
        panelReady &&
        controller != null &&
        bridge != null &&
        bridge.isCurrentConnection) {
      final healthy =
          await WebPanelPageProbe.canResume(controller, bridge.secondaryPath);
      if (!mounted || controller != panelController || bridge != panelBridge) {
        return;
      }
      if (healthy) {
        needsRecovery = false;
        return;
      }
    }
    if (mounted) await recoverPanel();
  }
}
