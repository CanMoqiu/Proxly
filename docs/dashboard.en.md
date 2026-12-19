# User guide

[简体中文](dashboard.zh-CN.md) · **English** · [Documentation](README.en.md)

## Connection setup

1. On the welcome page, review and accept the Terms of Use, Disclaimer, and Privacy Policy, then select **Get started**. After setup, you can revisit them under **Settings → About Proxly → Legal documents**.
2. In **Preferences**, choose an appearance. If you have a Proxly JSON backup, select **Import app configuration**. [See backup and restore](#backup-and-restore)
3. In **Connection settings**, enter the device details required by the selected backend. You can select **Test connection** before selecting **Finish setup** to save.

Use a LAN IP, `.local` or `.lan` domain, or LAN hostname. The default controller port is `9090`. A blank device name uses the controller address and port. Enter the same `secret` as on the controller. Select **Test connection** to check API access.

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

## App updates

- In **Settings → About Proxly**, check for updates or turn off automatic update checks. When enabled, checks run on cold launch and on return after at least five minutes in the background. A successful check suppresses automatic checks for 24 hours. A failed check can retry on the next trigger after five minutes. **Skip this version** stops automatic reminders for that version. You can still check manually and install it.
- On Android, the update dialog downloads the APK and opens the installer. On iOS, the update dialog downloads the IPA to Files. For its location and installation steps, see the [iOS installation guide](ios-selfsign.en.md#updates-and-renewal).

## Backup and restore

| Scenario | Where to go and what happens |
| --- | --- |
| Export a backup | Select **Export app configuration** under **Settings → Advanced options** to save app preferences, the Home layout, and device profiles as `Proxly-Configuration.json` |
| Restore to an app already set up | Select **Import app configuration** on the same card. After confirmation, Proxly applies the saved preferences and adds missing devices while retaining existing device credentials |
| Restore during first-time setup | Import under **Preferences**. Setup fills in the first device from the backup. Enter its credentials and select **Finish setup** to save |

Backups exclude controller secrets, SSH passwords, and SSH trust records. After importing, enter the credentials and verify the host fingerprint as needed for each device. Manage panel preferences through [Zashboard's import controls](bundled-zashboard.en.md#importing-settings).

## Advanced options

**Show floating theme button** is visible in Advanced options. Its switch controls whether the button appears. The five-tap gesture on the About icon is temporarily disabled.

When developer mode was already enabled, manually restarting OpenClash from **Runtime actions** prompts to clear its runtime log before restarting. If clearing the log fails, the service keeps running.

## Adapter support

| Feature | OpenClash | Nikki | Mihomo generic configuration |
| --- | --- | --- | --- |
| Home status, traffic, and runtime overview | Supported | Supported | Subject to controller API support |
| Proxies, rules, and connections | Zashboard | Zashboard | Zashboard |
| Proxy mode | Supported | Supported | Supported |
| DNS mode, traffic handling, bypass, sniffing, DNS respect-rules | Supported | Supported with the limits below | No dedicated settings |
| Streaming auto-selection | When supported by the device | Unsupported | Unsupported |
| YAML management and service restart | Supported | Supported; subscription caches are read-only | Unsupported |

Software without a dedicated adapter uses Mihomo generic configuration. Software and core are displayed separately; a Mihomo core does not imply OpenClash management.

### sing-box

Enable [`experimental.clash_api`](https://sing-box.sagernet.org/en/docs/configuration/experimental/clash-api/) in the sing-box JSON configuration. Use a listen address that Proxly can reach and set an API secret. Manual selection is temporarily disabled. Home still shows runtime information for devices recognized as sing-box, and the bottom bar shows Home and Settings. Manage the JSON file and process on the sing-box host.

### PassWall

Manual selection of [PassWall](https://github.com/Openwrt-Passwall/openwrt-passwall) is temporarily disabled. Existing PassWall profiles still connect using the router address and SSH credentials, and the bottom bar shows only Home and Settings. Verify the host fingerprint on first connection. Home shows whether PassWall is enabled and running, displays the configured default node, and can restart an enabled service. Use LuCI to edit nodes, subscriptions, and access control.

### Nikki

- TCP/UDP handling uses combinations of Redirect, TPROXY, and TUN as presets.
- The Proxy and Connections tabs use Zashboard. The Current configuration and Quick settings cards and the restart action on Home use Nikki's OpenWrt configuration and service.
- Mainland bypass enables mainland IPv4 and IPv6 bypass together; Off disables both. If their current values differ, either choice sets them to the same value.
- Core-only mode hides quick settings. With mixin-file overrides, only area bypass remains available.
- Local profiles use `/etc/nikki/profiles`. Subscription caches under `/etc/nikki/subscriptions` are read-only; upload and activate a local profile to modify the content. The generated `/etc/nikki/run/config.yaml` is not an editing target.

The adapter does not cover every Nikki LuCI option. Available quick settings depend on the device's current configuration.

## YAML management

Current configuration shows the active configuration. Switching requires selecting a file and confirming; the app saves the reference, restarts the proxy service, and verifies the result. A restart may interrupt existing connections.

Edit configuration opens the editor. The filename at the top selects a document to edit without activating it. The top-right file menu provides upload, rename, export, and delete.

| Operation | Notes |
| --- | --- |
| Save | Writes the current file; on exit, changes to the active configuration can be followed by a service restart |
| Upload | Overwriting requires confirmation; uploading another file does not activate it |
| Export | Includes unsaved edits without writing to the router |
| Rename | Preserves edits; switch away before renaming an active subscription file |
| Delete | Requires confirmation; the active configuration cannot be deleted, and an unknown active state blocks deletion and renaming |
| Switch editing file | Save, discard, or cancel when there are unsaved edits |

Only `.yaml` / `.yml` files in supported directories are handled, up to `5 MiB` each. OpenClash supports `/etc/openclash/config`, `/openclash/config`, `/etc/clash/config`, and `/root/.config/clash/config`; uploads go to `/etc/openclash/config`. Files that failed to load cannot be saved.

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
