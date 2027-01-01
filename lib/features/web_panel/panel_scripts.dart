part of '../../services/web_panel_service.dart';

class WebPanelAuthScript {
  WebPanelAuthScript._();

  static String build({
    required String hostname,
    required String port,
    required String secondaryPath,
    bool dispatchEvents = false,
  }) {
    final apiList = jsonEncode([
      {
        'uuid': 'proxly-current',
        'type': 'clash',
        'protocol': 'http',
        'secondaryPath': secondaryPath,
        'host': hostname,
        'port': port,
        'password': '',
        'label': 'Proxly',
        'disableUpgradeCore': false,
      }
    ]);
    final apiListLiteral = jsonEncode(apiList);
    final activeUuidLiteral = jsonEncode('proxly-current');
    final dispatchLiteral = dispatchEvents ? 'true' : 'false';

    return """
      (function(){try{
        const apiList = $apiListLiteral;
        const activeUuid = $activeUuidLiteral;
        localStorage.setItem('setup/api-list', apiList);
        localStorage.setItem('setup/active-uuid', activeUuid);
        if ($dispatchLiteral) {
          [
            ['setup/api-list', apiList],
            ['setup/active-uuid', activeUuid]
          ].forEach(function([key, value]) {
            window.dispatchEvent(new StorageEvent('storage', {
              key: key,
              newValue: value,
              storageArea: window.localStorage
            }));
          });
        }
      }catch(e){}})();
    """;
  }
}

class WebPanelCoreSettingsSyncScript {
  WebPanelCoreSettingsSyncScript._();

  static const pendingStorageKey = '__proxly_core_settings_import_pending_v1';

  static String build() {
    final pendingKey = jsonEncode(pendingStorageKey);
    return """
      (function(){try{
        const stateKey = '__proxlyCoreSettingsSyncV1';
        const pendingKey = $pendingKey;
        if (window[stateKey]) {
          window.__proxlyCoreImportPending =
            sessionStorage.getItem(pendingKey) !== null;
          return;
        }
        window[stateKey] = true;
        window.__proxlyCoreImportPending =
          sessionStorage.getItem(pendingKey) !== null;

        let candidate = null;
        function isCoreSettingsRequest(url, method) {
          if (String(method || 'GET').toUpperCase() !== 'GET') return false;
          try {
            const parsed = new URL(String(url || ''), window.location.href);
            return parsed.pathname.endsWith('/storage/zashboard');
          } catch (_) {
            return false;
          }
        }
        function captureCandidate(value) {
          if (!value || typeof value !== 'object' || Array.isArray(value)) {
            return;
          }
          candidate = value;
        }
        function markConfirmedImport(key, value) {
          if (candidate && key === 'cache/auto-sync-settings-hash') {
            candidate = null;
            return;
          }
          if (!candidate || !String(key || '').startsWith('config/')) return;
          if (!Object.prototype.hasOwnProperty.call(candidate, key)) return;
          if (String(candidate[key]) !== String(value)) return;
          sessionStorage.setItem(pendingKey, JSON.stringify(candidate));
          window.__proxlyCoreImportPending = true;
          candidate = null;
        }

        const originalSetItem = Storage.prototype.setItem;
        Storage.prototype.setItem = function(key, value) {
          if (this === window.localStorage) {
            markConfirmedImport(String(key), String(value));
            // Keep pre-import state until Flutter validates and merges the batch.
            if (window.__proxlyCoreImportPending && String(key).startsWith('config/')) return;
          }
          return originalSetItem.apply(this, arguments);
        };

        // The bundled file importer writes config entries synchronously in
        // FileReader.onload, then reloads the document, just like core sync.
        if (typeof FileReader === 'function') {
          const read = FileReader.prototype.readAsText;
          FileReader.prototype.readAsText = function(file) {
            this.addEventListener('load', function() {
              try {
                const data=JSON.parse(this.result);
                if (!data || !Object.keys(data).some(k=>k.startsWith('config/'))) return;
                captureCandidate(data);
                setTimeout(()=>{ if(candidate===data) candidate=null; },0);
              } catch (_) {}
            }, {capture:true, once:true});
            return read.apply(this,arguments);
          };
        }
        const originalFetch = window.fetch;
        if (typeof originalFetch === 'function') {
          window.fetch = function(input, init) {
            const url = typeof input === 'string' ? input :
              (input && input.url) || '';
            const method = (init && init.method) ||
              (input && input.method) || 'GET';
            const responsePromise = originalFetch.apply(this, arguments);
            if (!isCoreSettingsRequest(url, method)) return responsePromise;
            return responsePromise.then(async function(response) {
              if (response && response.ok) {
                try { captureCandidate(await response.clone().json()); } catch (_) {}
              }
              return response;
            });
          };
        }

        const originalOpen = XMLHttpRequest.prototype.open;
        const originalSend = XMLHttpRequest.prototype.send;
        XMLHttpRequest.prototype.open = function(method, url) {
          this.__proxlyCoreSettingsRequest =
            isCoreSettingsRequest(url, method);
          return originalOpen.apply(this, arguments);
        };
        XMLHttpRequest.prototype.send = function() {
          if (this.__proxlyCoreSettingsRequest) {
            this.addEventListener('load', function() {
              if (this.status < 200 || this.status >= 300) return;
              try {
                const value = this.responseType === 'json'
                  ? this.response
                  : JSON.parse(this.responseText);
                captureCandidate(value);
              } catch (_) {}
            }, { capture: true, once: true });
          }
          return originalSend.apply(this, arguments);
        };
      }catch(e){}})();
    """;
  }

  static String consumePending() {
    final pendingKey = jsonEncode(pendingStorageKey);
    return """
      (function(){try{
        const key = $pendingKey;
        const raw = sessionStorage.getItem(key);
        if (raw !== null) sessionStorage.removeItem(key);
        window.__proxlyCoreImportPending = false;
        return raw;
      }catch(e){ return null; }})();
    """;
  }
}

class WebPanelLayoutScript {
  WebPanelLayoutScript._();

  // Flutter already positions the WebView below its status bar and app bar.
  static const nativeInsets = r'''
(() => {
  function apply() {
    if (document.getElementById('__proxly_native_insets')) return;
    const style = document.createElement('style');
    style.id = '__proxly_native_insets';
    style.textContent = `
      #app-content .home-page .overlay-glass.top-0.left-0.right-0 {
        padding-top: 0 !important;
      }
      #app-content > .status-bar-tint { display: none !important; }
    `;
    (document.head || document.documentElement).appendChild(style);
  }
  if (document.documentElement) apply();
  else document.addEventListener('DOMContentLoaded', apply, {once: true});
})();
''';

  static String buildDockless({
    bool proxyTab = false,
    bool connectionsTab = false,
  }) {
    assert(
      !(proxyTab && connectionsTab),
      'Proxy and connections scroll modes are mutually exclusive.',
    );
    final markerClass = proxyTab
        ? '__proxly_dockless __proxly_proxy_tab_scroll'
        : connectionsTab
            ? '__proxly_dockless __proxly_connections_tab_scroll'
            : '__proxly_dockless';
    final styleId = proxyTab
        ? '__proxly_dockless_proxy_style'
        : connectionsTab
            ? '__proxly_dockless_connections_style'
            : '__proxly_dockless_layout_style';
    final css = <String>[
      'html.__proxly_dockless { height: var(--app-height, 100dvh) !important; max-height: var(--app-height, 100dvh) !important; overflow: hidden !important; overscroll-behavior: none !important; }',
      'html.__proxly_dockless body, html.__proxly_dockless #app, html.__proxly_dockless #app-content { height: var(--app-height, 100dvh) !important; min-height: 0 !important; max-height: var(--app-height, 100dvh) !important; overflow: hidden !important; overscroll-behavior: none !important; }',
      'html.__proxly_dockless body { margin: 0 !important; }',
      'html.__proxly_dockless .home-page { height: 100% !important; min-height: 0 !important; max-height: 100% !important; overflow: hidden !important; }',
      // Keep an invisible zero-height box at the viewport bottom. Zashboard
      // measures its top to size virtual lists; display:none would add an
      // entire viewport of blank padding to those lists.
      'html.__proxly_dockless .home-page .dock, html.__proxly_dockless .home-page nav.tab-bar { display: flex !important; position: fixed !important; top: 100% !important; bottom: auto !important; height: 0 !important; min-height: 0 !important; padding: 0 !important; margin: 0 !important; border: 0 !important; transform: none !important; overflow: hidden !important; visibility: hidden !important; pointer-events: none !important; }',
      'html.__proxly_dockless .home-page .dock + .fixed.bottom-0, html.__proxly_dockless .home-page nav.tab-bar + .fixed.bottom-0 { display: none !important; }',
      if (proxyTab)
        'html.__proxly_proxy_tab_scroll .home-page > [class~="relative"][class~="flex-1"][class~="overflow-hidden"] > [class~="absolute"][class~="flex"][class~="h-full"][class~="w-full"][class~="flex-col"][class~="overflow-y-auto"]:has([class~="h-full"][class~="min-w-0"][class~="flex-1"][class~="overflow-y-scroll"]) { overflow-y: hidden !important; overscroll-behavior-y: none !important; }',
      if (proxyTab)
        'html.__proxly_proxy_tab_scroll .home-page [class~="h-full"][class~="min-w-0"][class~="flex-1"][class~="overflow-y-scroll"] { height: 100% !important; min-height: 0 !important; max-height: 100% !important; overflow-y: scroll !important; overscroll-behavior-y: none !important; touch-action: pan-y !important; -webkit-overflow-scrolling: touch !important; scroll-padding-bottom: 0 !important; padding-bottom: 0 !important; }',
      if (connectionsTab)
        'html.__proxly_connections_tab_scroll .home-page > [class~="relative"][class~="flex-1"][class~="overflow-hidden"] > [class~="absolute"][class~="flex"][class~="h-full"][class~="w-full"][class~="flex-col"][class~="overflow-y-auto"] { overflow-y: hidden !important; overscroll-behavior-y: none !important; }',
      if (connectionsTab)
        'html.__proxly_connections_tab_scroll .home-page [class~="relative"][class~="flex"][class~="size-full"][class~="flex-col"][class~="overflow-hidden"] { height: 100% !important; min-height: 0 !important; max-height: 100% !important; padding-bottom: 0 !important; }',
      if (connectionsTab)
        'html.__proxly_connections_tab_scroll .home-page [class~="relative"][class~="flex"][class~="size-full"][class~="flex-col"][class~="overflow-hidden"] > [class~="flex"][class~="h-full"][class~="w-full"][class~="flex-col"][class~="overflow-y-auto"] { height: 100% !important; min-height: 0 !important; max-height: 100% !important; flex: 1 1 auto !important; overflow-y: auto !important; overscroll-behavior-y: none !important; touch-action: pan-y !important; -webkit-overflow-scrolling: touch !important; scroll-padding-bottom: 0 !important; padding-bottom: 0 !important; }',
      if (connectionsTab)
        'html.__proxly_connections_tab_scroll .home-page [class~="relative"][class~="flex"][class~="size-full"][class~="flex-col"][class~="overflow-hidden"] > .base-container.m-3.h-full.overflow-auto { height: auto !important; min-height: 0 !important; max-height: none !important; flex: 1 1 auto !important; margin-bottom: 0 !important; overflow: auto !important; overscroll-behavior-y: none !important; touch-action: pan-y !important; -webkit-overflow-scrolling: touch !important; scroll-padding-bottom: 0 !important; padding-bottom: 0 !important; }',
    ].join('\n');

    return """
      (function(){try{
        const stateKey = '__proxlyDocklessLayoutV4';
        const styleId = ${jsonEncode(styleId)};
        const css = ${jsonEncode(css)};
        const markerClasses = ${jsonEncode(markerClass)}.split(' ');
        const state = window[stateKey] || (window[stateKey] = {});

        function viewportHeight() {
          return (window.visualViewport && window.visualViewport.height) ||
            window.innerHeight ||
            document.documentElement.clientHeight ||
            0;
        }

        function applyViewportHeight() {
          const height = viewportHeight();
          if (height > 0) {
            document.documentElement.style.setProperty(
              '--app-height',
              height + 'px'
            );
          }
        }

        function ensureStyle() {
          let style = document.getElementById(styleId);
          if (!style) {
            style = document.createElement('style');
            style.id = styleId;
            (document.head || document.documentElement).appendChild(style);
          }
          if (style.textContent !== css) {
            style.textContent = css;
          }
        }

        function applyDocklessLayout() {
          document.documentElement.classList.add.apply(
            document.documentElement.classList,
            markerClasses
          );
          applyViewportHeight();
          ensureStyle();
        }

        if (state.version === 4 && state.apply) {
          state.apply();
          return;
        }

        state.version = 4;
        state.apply = applyDocklessLayout;

        window.addEventListener('resize', applyViewportHeight);
        window.addEventListener('orientationchange', applyViewportHeight);
        if (window.visualViewport) {
          window.visualViewport.addEventListener(
            'resize',
            applyViewportHeight
          );
        }
        window.addEventListener('load', applyDocklessLayout, { once: true });
        document.addEventListener(
          'DOMContentLoaded',
          applyDocklessLayout,
          { once: true }
        );

        applyDocklessLayout();
      }catch(e){}})();
    """;
  }
}

class WebPanelAppearanceScript {
  WebPanelAppearanceScript._();

  static String build({
    required bool isDark,
    required String language,
    bool dispatchEvents = false,
  }) {
    final themeLiteral = jsonEncode(isDark ? 'dark' : 'light');
    final languageLiteral = jsonEncode(language);
    final dispatchLiteral = dispatchEvents ? 'true' : 'false';

    return """
      (function(){try{
        const theme = $themeLiteral;
        const language = $languageLiteral;
        const shouldDispatch = $dispatchLiteral;
        function setManagedItem(key, value) {
          const oldValue = localStorage.getItem(key);
          localStorage.setItem(key, value);
          if (shouldDispatch) {
            window.dispatchEvent(new StorageEvent('storage', {
              key: key,
              oldValue: oldValue,
              newValue: value,
              url: window.location.href,
              storageArea: window.localStorage
            }));
          }
        }
        function setNavigatorLocale() {
          try {
            Object.defineProperty(navigator, 'language', {
              get: function() { return language; },
              configurable: true
            });
            Object.defineProperty(navigator, 'languages', {
              get: function() { return [language]; },
              configurable: true
            });
          } catch (_) {}
        }
        function applyDom() {
          document.documentElement.lang = language;
          document.documentElement.setAttribute('data-theme', theme);
          document.documentElement.style.colorScheme = theme;
          if (document.body) {
            document.body.setAttribute('data-theme', theme);
            document.body.style.colorScheme = theme;
          }
        }
        setNavigatorLocale();
        setManagedItem('config/auto-theme', 'false');
        setManagedItem('config/default-theme', theme);
        setManagedItem('config/dark-theme', 'dark');
        setManagedItem('config/language', language);
        applyDom();
        document.addEventListener('DOMContentLoaded', applyDom, { once: true });
        requestAnimationFrame(applyDom);
        if (shouldDispatch) {
          window.dispatchEvent(new CustomEvent('proxly:appearance-change', {
            detail: { theme: theme, language: language }
          }));
          window.dispatchEvent(new Event('resize'));
          try { window.dispatchEvent(new Event('visibilitychange')); } catch (_) {}
          try { document.dispatchEvent(new Event('visibilitychange')); } catch (_) {}
          try { window.dispatchEvent(new PopStateEvent('popstate', { state: history.state })); } catch (_) {}
          try { window.dispatchEvent(new HashChangeEvent('hashchange')); } catch (_) {}
        }
      }catch(e){}})();
    """;
  }
}
