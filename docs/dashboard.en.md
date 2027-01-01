# User guide

[简体中文](dashboard.zh-CN.md) · **English** · [Documentation](README.en.md)

## Connection setup

1. On the welcome page, review and accept the Terms of Use, Disclaimer, and Privacy Policy, then select **Get started**. After setup, you can revisit them under **Settings → About Proxly → Legal documents**.
2. In **Preferences**, choose a theme, navigation style, transition animation, and the Proxies and Connections panel. Native is the default. If you have a Proxly JSON backup, select **Import app configuration** first. [See backup and restore](#backup-and-restore)
3. In **Connection settings**, enter the device details required by the selected backend. You can select **Test connection** before selecting **Finish setup** to save.

Use a LAN IP, `.local` or `.lan` domain, or LAN hostname. The default controller port is `9090`. A blank device name uses the controller address and port. Enter the same `secret` as on the controller. Select **Test connection** to check API access. The controller uses HTTP on your LAN. Use a trusted network. HTTPS addresses are rejected.

For OpenClash or Nikki configuration management, quick settings, and restart, also enter the SSH password. The account is `root`; the default port is `22` and can be changed. Verify the host fingerprint shown on the first SSH connection before accepting it.

Select **Finish setup** to detect the proxy software and core. You can choose **Proxy backend** manually in the connection form or save the device and connect later. When detection is inconclusive, the app keeps any confirmed backend. New devices can use Mihomo generic configuration.

A backend you select and save in Settings takes priority. Automatic detection resumes on cold launch or after at least five minutes in the background. Brief interruptions preserve the manual selection. A confirmation prompt appears only on Home when the controller is reachable.

Backends share the address, ports, and credentials for a given device. Changing backends keeps those entries. The device stores fields its current backend does not use. Fields with no saved value start empty.

### Managing multiple devices

Open **Settings → Controller settings → Switch** to see the device list. Select a device to switch immediately, or use **Add device** to save a separate address, credentials, and backend. To edit an existing device, switch to it first, then edit and save the controller card. Swipe left on an inactive device to delete it after confirmation. Wait for any active remote operation to finish before switching.

Fields start empty during first-time setup and when adding a device. If you focus an empty address or port field and leave it blank, the address fills with `192.168.1.1`, the controller port uses the port included in the address or defaults to `9090`, and the SSH port fills with `22`.

In **Controller settings**, the address and controller port also fill with defaults when focus leaves an empty field. An orange outline marks unsaved changes. Leaving the Settings tab restores the saved form values.

## Home

The active device appears to the left of the Home title. The default card order is Runtime status, Traffic information, Overview, Current configuration, Runtime actions, and Quick settings.

Open **Customize dashboard** at the bottom. Touch and hold a card to reorder it, or tap the red minus in its upper-right corner to hide it. Hidden cards appear in their default order under **Available to add**. Tap the plus button on the left to put a card back on the dashboard. Changes save locally. **Reset layout** restores the default order and visibility.

Devices and proxy backends share the Home layout. Unsupported cards and options disappear from Home and Customize dashboard. Available cards return to their saved positions. Cards that have never been arranged follow the arranged cards. Manually hidden cards stay hidden.

Use **Clear Fake IP cache** under **Runtime actions** if stale mappings affect domain access after a DNS or Fake IP configuration change. The core rebuilds mappings as new DNS queries arrive.

## Appearance, rules, and logs

- **Theme** offers system, light, and dark modes, including a true-black background in dark mode. Choose a docked or floating navigation bar and no transition, slide, or fade. Select **More** during setup or open **Settings → Theme** to access the complete theme page. The floating bar offers Standard and Enhanced effects.
- **Rules** in Settings shows controller rules in their original order. Search by type, match content, or policy. All space-separated regular expression terms must match. You can view rule providers and hide the selected node or latency from the short proxy chain. The page is read-only, and group icons follow the active device.
- **Controller logs** in Settings supports search and filters for debug, info, warning, and error. Pausing drops incoming records. Clearing removes only the records shown on the page.

## App updates

- In **Settings → About Proxly → Update version**, choose Release (default) or Test build. Proxly remembers your selection and checks immediately. Release offers stable releases only. Test build also includes test releases. Switching never downgrades the app. Check intervals and skipped versions are tracked separately for each channel.
- In **Settings → About Proxly**, check for updates or turn off automatic update checks. When enabled, checks run on cold launch and on return after at least five minutes in the background. A successful check suppresses automatic checks for 24 hours. A failed check can retry on the next trigger after five minutes. **Skip this version** stops automatic reminders for that version. You can still check manually and install it.
- Android prefers the APK for the running architecture and falls back to the same-version universal APK if the matching package is missing or lacks a valid digest. For manual downloads, choose one APK. On iOS, the update dialog downloads the IPA to Files. For its location and installation steps, see the [iOS installation guide](ios-selfsign.en.md#updates-and-renewal). In-app downloads require a valid SHA-256 digest from GitHub. iOS only accepts the IPA named for the release version.

## Backup and restore

| Scenario | Where to go and what happens |
| --- | --- |
| Local backup | Under **Settings → Advanced options → Configuration**, select **Export app configuration** to save `Proxly-Configuration.json`. Select **Import app configuration** to open a local backup |
| Router backup | Select a real device and enter its SSH password. Confirm **Upload to router** to replace the single backup at `/etc/proxly/configuration.json` on that router. Select **Import from router** to read and confirm restoration |
| First-time setup | Import a local file under **Preferences** and enter credentials for the first device. If you skip local import and enter an SSH password, Home opens first. Once connected, Proxly checks once over trusted SSH. Only a valid backup prompts you to restore. Current connection details are kept |

Both destinations include appearance, language, Home layout, runtime preferences, update channel and skipped versions, panel choice, native rule visibility settings for current nodes and latency, real device names, addresses, ports and backends, plus per-device phone and tablet connection layouts and selected Zashboard display settings. Import applies preferences and adds missing devices while preserving existing credentials. During setup, you can adjust imported appearance and panel choices before finishing. Only import trusted backups.

Each device stores proxy group icons by group name. Local images are embedded and remote icons retain their HTTPS addresses. Restore replaces matching icons and keeps the others. Older backups leave icons untouched. Invalid images and links containing login details or sensitive parameters are skipped. The backup limit is 5 MiB.

Backups exclude controller secrets, SSH passwords, host trust records, demo packages, caches, browsing history and raw web storage. Enter credentials and verify fingerprints for new devices. Use [Zashboard’s import controls](bundled-zashboard.en.md#importing-settings) for other panel settings.

## Advanced options

**Show floating theme button** is visible in Advanced options. Its switch controls whether the button appears. The five-tap gesture on the About icon is temporarily disabled.

With **Clear proxy logs before restart** enabled, a manual restart from **Runtime actions** clears the same logs as the LuCI buttons for OpenClash (runtime), Nikki (app and core), or PassWall (main log). Cleanup failure cancels the restart. The setting skips sing-box and generic profiles and excludes system logs, debug logs, and caches.

## Clear cache

The **Clear cache** row under **Settings → Advanced options** estimates the size of identifiable files. Only recognizable HTTP disk cache directories count toward the web estimate. Actual space reclaimed may differ.

Proxly clears temporary import and export copies on startup and after at least five minutes in the background. HTTP cache cleanup runs automatically only when the app or panel version changes. **Clear** also removes idle Android updates (including installable APKs), incomplete iOS downloads, obsolete dashboard versions and staging files, and partial demo downloads. Cleared APKs must be downloaded again before installation.

Manual cleanup also removes idle shared GeoIP databases, verified former panel caches, and leftover panel settings for deleted devices. Only the shared database files among these contribute to the estimate. Deleting a device removes its panel snapshot and both phone and tablet connection layouts. If caches are busy or a previous port cannot be verified, Proxly skips those items and reports a partial cleanup.

Active files, saved IPAs, user exports, installed demo data, the current dashboard, site preferences, and device settings are preserved.

## Adapter support

| Feature | OpenClash | Nikki | Mihomo generic configuration |
| --- | --- | --- | --- |
| Home status, traffic, and runtime overview | Supported | Supported | Subject to controller API support |
| Native Proxies and Connections | Supported | Supported | Supported |
| Native rules and rule providers | Supported | Supported | Subject to controller API support |
| Live controller logs | Supported | Supported | Subject to controller API support |
| Proxy mode | Supported | Supported | Supported |
| DNS mode, traffic handling, bypass, sniffing, DNS respect-rules | Supported | Supported with the limits below | No dedicated settings |
| Streaming auto-selection | When supported by the device | Unsupported | Unsupported |
| YAML management and service restart | Supported | Supported; subscription caches are read-only | Unsupported |

Software without a dedicated adapter uses Mihomo generic configuration. Software and core are displayed separately; a Mihomo core does not imply OpenClash management.

### sing-box

Enable [`experimental.clash_api`](https://sing-box.sagernet.org/en/docs/configuration/experimental/clash-api/) in the sing-box JSON configuration. Use a listen address that Proxly can reach and set an API secret. Selecting sing-box shows only Home and Settings. Home displays runtime information and can close connections and clear DNS and Fake IP caches on versions with the corresponding API endpoints. Restart requires root SSH access and the enabled standalone OpenWrt service `/etc/init.d/sing-box`. Restart requires a single standalone instance owning the controller port. Proxly checks for a new process and a healthy API afterward. Manage JSON on the host.

### PassWall

Select [PassWall](https://github.com/Openwrt-Passwall/openwrt-passwall) and connect using the router address and SSH credentials. The bottom bar shows only Home and Settings. Verify the host fingerprint on first connection. Home shows whether PassWall is enabled and running, displays the configured default node, and can start, stop or restart an enabled service. Proxly checks the default proxy process after each action. Stop affects the entire service without changing boot settings. Use LuCI when the service is disabled, only ACL rules are configured, or process status is unclear. Use LuCI to edit nodes, subscriptions, and access control.

### Nikki

- TCP/UDP handling uses combinations of Redirect, TPROXY, and TUN as presets.
- The Current configuration and Quick settings cards and the restart action on Home use Nikki's OpenWrt configuration and service.
- Mainland bypass enables mainland IPv4 and IPv6 bypass together; Off disables both. If their current values differ, either choice sets them to the same value.
- Core-only mode hides quick settings. With mixin-file overrides, only area bypass remains available.
- Local profiles use `/etc/nikki/profiles`. Subscription caches under `/etc/nikki/subscriptions` are read-only; upload and activate a local profile to modify the content. The generated `/etc/nikki/run/config.yaml` is not an editing target.

The adapter does not cover every Nikki LuCI option. Available quick settings depend on the device's current configuration.

## YAML management

Current configuration shows the active configuration. Switching requires selecting a file and confirming; the app saves the reference, restarts the proxy service, and verifies the result. A restart may interrupt existing connections.

Edit configuration opens the editor. The filename at the top selects a document to edit without activating it. The top-right file menu provides upload, rename, export, and delete.

| Operation | Notes |
| --- | --- |
| Save | A checkmark appears for three seconds after a successful write. On exit, you can restart the service if the active file changed. |
| Upload | Overwriting requires confirmation; uploading another file does not activate it |
| Export | Includes unsaved edits without writing to the router |
| Rename | Preserves edits; switch away before renaming an active subscription file |
| Delete | Requires confirmation; the active configuration cannot be deleted, and an unknown active state blocks deletion and renaming |
| Switch editing file | Save, discard, or cancel when there are unsaved edits |

Imports and new names require `.yaml`. Existing `.yml` files remain readable. Files must be in a supported directory and can be up to `5 MiB` each. OpenClash supports `/etc/openclash/config`, `/openclash/config`, `/etc/clash/config`, and `/root/.config/clash/config`; uploads go to `/etc/openclash/config`. Files that failed to load cannot be saved.

### SFTP unavailable

Listing files uses SSH; reading and writing use SFTP. If files appear but cannot be opened, use the editor's SFTP diagnosis. When an OpenWrt component is confirmed missing, review and confirm the command to install `openssh-sftp-server` through `opkg` or `apk`. Root access is required.

After an installation timeout or disconnect, recheck before retrying. If the component is present but the handshake fails, check SSH's SFTP configuration. Network and authentication failures do not imply a missing component.

## Refresh and troubleshooting

Home refreshes while visible in the foreground. Runtime data updates about every second, subscriptions every 30 seconds, and configuration and quick settings every 15 seconds after successful reads. Manual refresh and reconnection trigger an immediate read. Changing tabs or backgrounding pauses the relevant polling.

| Symptom | Action |
| --- | --- |
| Cannot connect | Check the network, controller address, port, and `external-controller`; on iOS, also check Local Network permission |
| Authentication failed | Check the controller secret; for SSH, separately verify password, port, and host fingerprint |
| Web panel failed to load | Retry; a visible foreground offline page checks for recovery automatically, while authentication errors require corrected settings |
| Settings saved but restart failed | Retry through the restart control; confirmed saves do not need another write |
| Operation result unconfirmed | Check the router's actual state and refresh before retrying to avoid duplicate operations |

See the [Zashboard guide](bundled-zashboard.en.md) for layout, imports, and updates.

## Try the demo

Select **Demo** next to the **Connection settings** title during setup. If you already have a device, open **Settings → Controller settings → Switch** and select **Demo** to the left of **Add device**. Review the size and confirm the download. Proxly activates the demo automatically.

- **Explore offline.** The core version on Home reads `Demo`. Home, Proxies, and Connections share a five-minute loop of OpenClash data. Node changes, restarts, and YAML edits affect only the current demo session. App preferences persist locally.
- **Connect a real device.** Select **Add device**, save the details, then select the new device. You stay in Settings. You can keep the demo alongside other devices. App backups exclude it.
- **Remove the package.** Switch to another device, swipe left on Demo, and confirm deletion. If Demo is your only device, cancel and add a device first or select **Delete and return to setup**. You can then import a backup or connect a device. Your app preferences are preserved.
