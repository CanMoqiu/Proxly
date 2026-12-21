# Dialog interaction rules

[简体中文](popup-interactions.zh-CN.md) · **English** · [Documentation](README.en.md)

Applies to native pages and native web-page toolbars. Zashboard's internal menus remain upstream-managed.

## Choosing components

| Purpose | Component | Behavior |
| --- | --- | --- |
| Single selection, file actions, import source | `AppOptionsSheet` | Mark the current item; selection returns a value, while backdrop, swipe down, or back cancels |
| Action or security confirmation | `AppDialog` | Name the action on the primary button; execute only after explicit confirmation |
| Filename or SSH password | Form within `AppDialog` | Show errors inline and retain input on failure |
| Custom lists such as device switching | `AppPopup.sheet` | Shared safe areas, padding, and drag indicator |
| Brief feedback | `AppFeedback` | Shared duration and placement |
| Persistent failure or restart | Page state and recovery controls | Dismissal does not undo a remote operation |

Option sheets keep the order supplied by the caller by default. App settings such as language and proxy backend can opt into `sortByLabel`, which compares labels character by character in 0–9, A–Z order, uses pinyin for Chinese characters, and puts the shorter label first when it is a prefix of another. Proxy groups, nodes, and other configuration-related options follow the order supplied by the configuration or controller.

## Results and asynchronous operations

Open through `AppPopup.dialog` / `AppPopup.sheet` and return results through `AppPopup.close`. Duplicate opens from the same source return null; SSH security confirmation from a different source can still appear.

Return results only after the exit animation and backdrop have finished, before opening the next confirmation or system picker. Repeated taps during exit must not close the underlying page. Callers own request exclusion, endpoint checks, timeouts, and retries; presentation components do not request router operations.

Place deletion last and use the danger color. Require confirmation for deletion, overwrite, installation, and SSH trust. Show the filename and the consequence of discarding changes. Keep editing and Discard share a row when space allows. The primary action reads Save and exit or Save and switch. A failed save keeps the current file open.

Use the default title color. Match actions to their controls. Restarts use dashboard yellow (white on #D97706 in light mode, black on #F6B94B in dark mode), including switch-and-restart and restart with log cleanup. Deletion and removing trust use the YAML delete color. Discard uses red text. Other confirmations use the theme primary color. Keep cancel and back secondary.

Disable buttons and back navigation as required during submission to prevent duplicate requests. SSH password saves disable submit, cancel, and system back; dismissing a download cancels it. After asynchronous completion, check that the page is still valid before navigation.

## Layout and checks

Align the bottom sheet title to the left and vertically center it in the same row as the centered drag handle. Place descriptions and secondary actions below the solid divider. Separate rows with padding and let long content scroll. Centered dialogs separate content from actions, stack three buttons, and wrap two when width is insufficient. Forms retain keyboard avoidance and inline validation.

Dialog buttons and option rows follow the [button, icon, and component layout standards](ui-controls.en.md). Ordinary taps are silent at the Flutter component layer.

Check both languages, large text, short screens, light/dark themes, and back navigation on both platforms. Cover repeated submissions, sequential confirmations, cancellation, retained input on failure, and asynchronous callbacks after dismissal.
