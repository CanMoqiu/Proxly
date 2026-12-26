# Zashboard panel

[简体中文](bundled-zashboard.md) · **English** · [Documentation](README.en.md)

Proxly bundles Zashboard; no dashboard files need to be deployed on the router. Proxy, Rules, and web Connections use it, while the standalone console provides full web navigation. Theme, language, and controller connection follow app settings.

## Layout and connection cards

Phones use the mobile layout; Android tablets and iPads use the desktop layout. Embedded tabs hide web navigation and the overview sidebar; the standalone console retains them. Connections use cards on phones and tablets, with the same customizable defaults.

Card fields, table columns, and chain display are saved per controller profile, with separate settings for phone and tablet layouts. The app manages display mode and sorting, and imports preserve connection content settings. The Proxy and Connections tabs use the bundled panel for OpenClash, Nikki, and generic Mihomo configurations.

The iOS Proxy page supports native history-back gestures from Rules to Proxy. Horizontal page swipes inside the panel are disabled; use page buttons or app navigation.

## Importing settings

Use the import control at the top right of Proxy to restore Zashboard panel preferences for the active controller. To back up app preferences, the Home layout, or device profiles, see [app configuration backup](dashboard.en.md#backup-and-restore).

The panel supports two import sources.

- **From core**: reads the controller's `/storage/zashboard` endpoint, requiring core support and saved settings.
- **From local JS file**: accepts Zashboard JSON data with `.json` or `.js` extensions; it does not execute JavaScript programs.

Files are limited to `5 MiB`, `2000` top-level keys, and `1 MiB` per serialized value. Imports apply to the active controller profile and filter credentials and app-managed settings. A failed import preserves existing settings. A successful import refreshes open panels.

## Loading and recovery

When the controller is online and Home or Proxy is in the foreground, the app prepares Proxy first and continues with web Connections. On Android and iOS, after five minutes or more in the background, panels are rebuilt when they next need to appear.

Console, Proxy, and Connections each reuse their last loopback port. If a port is busy, the app binds and remembers a new one. Each session gets a fresh bridge credential.

All three pages share the HTTP cache check. First use records the current versions. Cleanup runs when the app version, build number, or panel version changes. Site data that cannot be isolated by port is retained, along with cookies, panel preferences, and device credentials.

Manual cleanup checks only recorded former ports that the app can bind exclusively. After verifying the local address and Proxly session marker, it removes dashboard cache entries, stale connection metadata and recognized GeoIP data for that origin. Active, busy and unverified origins are preserved.

For connection lookups, the bundled panel shares the default country and ASN databases across pages on demand. Files are refreshed on next use after 30 days. A failed refresh can reuse a valid old copy. Custom sources and the globe view keep their upstream behavior.

## Updates and storage

Check, download, and install panel updates in Advanced options. SHA-256 and ZIP structure are verified before installation; failures retain the current panel. If download succeeded but activation failed, updating again retries activation only. An app update that changes the bundled panel version activates the new bundled version. Use Clear cache in Advanced options to remove inactive versions.

## Asset maintenance

| Item | Value |
| --- | --- |
| Bundled version | [v3.30.0](https://github.com/Zephyruso/zashboard/releases/tag/v3.30.0) |
| Upstream commit | `bf4f00bb8d905f8a78f627af7cf84457c4db53c4` |
| Distribution | Official `dist.zip` |
| SHA-256 | `1f91c014e61e768240a86ad0a9bd565b247ec5a0e26b125fb5d19076682905b7` |

Keep upstream distribution assets and the MIT license in `assets/web_panel/`. The local server answers the bundled panel's original Twemoji flag-font request with the identical `ProxlyFlags.woff2` file so the package carries a single copy. Adapt theme, authentication, navigation, fonts, and device layout through app-side scripts. See [bundled fonts](../assets/fonts/README.en.md) for flag-font provenance.

The server adapts the connection lookup module only when its filename and SHA-256 match, keeping upstream files intact. On upgrades, review the module interface and digest and run `test/features/web_panel/panel_cache_test.dart`. Unknown modules retain their upstream behavior.

Preserve these constraints:

- Tablets use a display shortest side of at least `600` logical pixels, independent of keyboard or split-screen window size.
- The hidden dock retains a zero-height positioning box at the viewport bottom for virtual-list spacing.
- Keep `config/disable-pull-to-refresh` at `false` to avoid upstream global touch interception blocking reverse scrolling at an edge. Native WebView settings and CSS control overscroll.
- Keep `config/swipe-in-pages` and `config/swipe-in-tabs` disabled. On iOS Proxy, disable only top-level web route transitions to avoid combining them with native history animation.
- Update archives are limited to `50 MiB` downloaded, `2000` entries, `20 MiB` per file, `100 MiB` extracted, and a `100:1` compression ratio. Reject out-of-bounds paths, duplicate paths, and symbolic links.

After upgrading assets, check offline startup, theme and language sync, imports, device layouts, edge scrolling, and iOS history-back behavior. Native integration tests do not replace physical-device touch verification.
