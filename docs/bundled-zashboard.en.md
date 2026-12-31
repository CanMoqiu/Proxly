# Zashboard panel

[简体中文](bundled-zashboard.md) · **English** · [Documentation](README.en.md)

Open the Zashboard console from Home. It follows the app theme, language, and active device. Settings also provides a separate native rules list and live controller logs.

## Native tabs

**Proxy and connection panels** in setup Preferences and Settings → Advanced options uses the same preference and defaults to Native. Selecting Zashboard switches both tabs to web views. Proxies warms up first, followed by Connections.

Tap or swipe across the Nodes and Subscriptions titles to switch tabs. A short underline marks the active tab. Search matches group names. Collapsed node groups show the current node’s latency beside the group mode. Expand to locate the selected node or test the group. Icons follow the active device’s Zashboard mappings.

Open **Proxy group icons** to the right of search on the native Nodes tab. Choose a group and enter an HTTPS image URL or pick a PNG, JPEG, WebP, GIF, or SVG file. Saving or removing an icon changes the active device’s mapping. Native Proxies, Connections, Rules, and Zashboard share it. **Import Zashboard settings** in the sheet accepts exported `.json` and `.js` files. It merges group names and icons only. Confirm to replace icons with matching group names. Embedded SVG icons retain their vector data and are saved as image data URLs.

Each subscription name is followed by its source and node availability. For example, `HTTP 22/34` means 22 of 34 nodes are available. Long names scroll. The card also shows the last update and reported usage. You can test the group or refresh an HTTP subscription without expanding its card. Like Zashboard, the source label uses the type reported by the core, such as HTTP, File, or Inline. When the active OpenClash or Nikki YAML is available over SSH, cards follow `proxy-providers` order. Otherwise, cards follow the controller response order.

Readings below 400 ms are green, 400–799 ms are orange, and 800 ms or more are red. Nested groups show the latency of the selected outbound. Reject and block nodes are excluded.

Subscriptions lists proxy-providers and excludes synthesized Compatible groups. The native view reads the latest health check from the core on entry and keeps readings in memory. Tap the lightning bolt or delay to test manually. Direct outbounds use Huawei’s HTTPS 204 endpoint in China. Other outbounds use Google’s HTTPS 204 endpoint. The app does not schedule probes.

Connections shows the host, source, duration, proxy chain, live rates, matched rule, and totals by default. It reuses the device’s saved card fields and chain preferences. Switch between active, closed, and all connections, filter by source, search, sort, change chain length, or pause refresh. Tap a card for the summary and raw details. Close all includes active connections hidden by the filter.

## Importing settings

Use the import control at the top right of the console to restore Zashboard panel preferences for the active controller. To back up app preferences, the Home layout, or device profiles, see [app configuration backup](dashboard.en.md#backup-and-restore).

The panel supports two import sources.

- **From core**: reads the controller's `/storage/zashboard` endpoint, requiring core support and saved settings.
- **From local JS file**: accepts Zashboard JSON data with `.json` or `.js` extensions; it does not execute JavaScript programs.

Files are limited to `5 MiB`, `2000` top-level keys, and `1 MiB` per serialized value. Imports apply to the active controller profile and filter credentials and app-managed settings. A failed import preserves existing settings. A successful import refreshes open panels.

## Loading and recovery

Native tabs request data when opened. Connection polling pauses while the tab is hidden. Web views reuse the last available local port and issue fresh credentials for every session.

First use records the current versions. Cleanup runs when the app version, build number, or panel version changes. Site data that cannot be isolated by port is retained, along with cookies, panel preferences, and device credentials.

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

The server adapts the connection lookup module only when its filename matches the module pattern and its SHA-256 matches a verified version, keeping upstream files intact. On upgrades, review the module interface and digest and run `test/features/web_panel/panel_cache_test.dart`. Unknown modules retain their upstream behavior.

Preserve these constraints:

- Tablets use a display shortest side of at least `600` logical pixels, independent of keyboard or split-screen window size.
- The hidden dock retains a zero-height positioning box at the viewport bottom for virtual-list spacing.
- Keep `config/disable-pull-to-refresh` at `false` to avoid upstream global touch interception blocking reverse scrolling at an edge. Native WebView settings and CSS control overscroll.
- Keep `config/swipe-in-pages` and `config/swipe-in-tabs` disabled. On iOS Proxy, disable only top-level web route transitions to avoid combining them with native history animation.
- Update archives are limited to `50 MiB` downloaded, `2000` entries, `20 MiB` per file, `100 MiB` extracted, and a `100:1` compression ratio. Reject out-of-bounds paths, duplicate paths, and symbolic links.

After upgrading assets, check offline startup, theme and language sync, imports, device layouts, edge scrolling, and iOS history-back behavior. Native integration tests do not replace physical-device touch verification.
