# Proxly buttons, function icons, and component layout

[简体中文](ui-controls.zh-CN.md) · **English** · [Contributing](../CONTRIBUTING.en.md)

These standards apply to Flutter screens on Android and iOS. Follow the [asset maintenance guide](bundled-zashboard.en.md#asset-maintenance) for Zashboard's own interface.

## Button implementation

**A regular tap gives visual feedback and stays silent.** Set `enableFeedback: false` in shared components when the Flutter control supports it. Components own press, ripple, and selection feedback. Use `showPressFeedback` to disable the press animation for a specific action while retaining interaction and focus semantics. Trigger haptics at explicit points such as the start of a drag. Leave window and system sound behavior to the OS.

| Action | Shared component |
| --- | --- |
| Primary, secondary, text, or destructive action | `AppActionButton` with an `AppButtonVariant` |
| Icon action | `AppIconButton` with a localized action name |
| Navigation, option rows, and compact pickers | `AppNavigationRow`, `AppSheetOptionTile`, and `AppSelectionPicker` |
| Short single-choice list | `AppSelect` |
| Bottom navigation | `AppBottomNavigationBar` |
| Custom hit region | `AppInkWell`, with the page defining the actionable area |

Pages supply labels, icons, state, and callbacks and decide when an operation starts, finishes, or retries. Shared components handle disabled, busy, selected, focus, and hit states. Disable repeat activation while busy and reuse the original slot for progress. Read each labeled action once and keep decorative icons out of separate focus stops. Migrate existing controls as their components change and reuse the shared theme and controls.

Use rounded rectangles with a 12 logical pixel radius for action and icon buttons. Dialog and sheet actions have no persistent fill or border. Keep their intent colors and press feedback. Circular add and remove badges and sliders retain their shapes.

**Clip ripples and press highlights to the visible control’s size, position and outline.** Extra hit padding only receives input. Even a tap in that padding paints feedback inside the badge circle, picker outline or visible action row. Ripples spread across the docked bar. The floating bar uses the moving selector and selected state without ripples. Each destination keeps its own hit target in both layouts.

Use Select for simple single-choice settings that apply immediately. Its trigger shows up and down chevrons, and the anchored menu marks the current choice with a theme-colored checkmark. A tap outside dismisses the menu. Menus use a shared flat surface. Align the menu edge with the trigger on the same side of the screen as the trigger’s center. Size the language and panel triggers for their longest options. Drag sliders from the selected segment. Tap another segment to select it directly. Use a sheet when options need grouping, descriptions, or extra actions.

## Hit targets, layout slots, and visible artwork

Design the hit target, layout slot, and visible artwork in that order. Adjust them independently. Use 48 × 48 logical pixels as the standard target for standalone controls on both platforms. For icon-only buttons, try a 40 × 40 visible background and 24 × 24 icon canvas on the same center. Keep dense editing controls' targets distinct and preserve editor focus. Inline legal links retain their line layout and individual keyboard activation.

`AppControlLayout` defines shared layout values. Start with an 8-pixel icon-to-label gap or 4 pixels for compact groups. Allow 12 pixels between a leading icon and row text, 16 pixels at page and card edges, and 24–32 pixels between separate functional groups. Assign each gap to a single layout layer.

Align icon centers, text starts, and trailing controls within a group. Check the asset canvas, padding, and visible outline when an icon looks small or off-center. Correct scale or optical position in the artwork while preserving the control center, text start, and hit target. Match the visual weight of the horizontal bars in add and remove icons. Follow the project's upstream license and attribution rules for new or replacement SVGs.

Choose file transfer icons for the specific action. When an arrow is used, import and upload point toward the recipient, while export and saving a copy point outward. Source options can use icons such as a folder or core, and a clearly labeled confirmation can use text alone.

Show the group icon next to its name in Proxies, Connections, Rules, and other group views. Native pages use the same device-specific icon mapping and controller icons. A group card can still use a default icon. Connection chains, rules, and other inline names show icons or emoji only when available. Keep log messages as plain text.

## Common components

| Component | Layout |
| --- | --- |
| Icon and label button | Center the icon, gap, and label as a group. Let long text wrap, grow taller, or move actions onto separate lines |
| Top and bottom bars | Align icons in matching slots and keep the target and slot stable when selection changes |
| Cards and corner actions | Reserve space for independent controls. In Home's available cards, only the plus button adds the card |
| Settings and sheets | Align leading icons and trailing slots in related rows. Use a compact rounded rectangle for pickers and preserve the touch target. Use muted colors for disabled rows and preserve their layout |
| Text fields | Align icons to the entry area and keep their centers stable as labels, hints, or errors appear |
| Dialogs and action groups | Use consistent heights, icon gaps, and insets. Stack actions when horizontal space is limited |
| Status and supporting icons | Place them beside the relevant content. Use text or shape as well as color for important states |

## Acceptance checks

- Check alignment, wrapping, and clipping on phones and tablets, in both languages and at larger text sizes. Check normal, pressed, selected, disabled, and busy states in light and dark themes.
- Tap the center, edge, neighboring control, and empty space to verify the hit region. Check that icons, labels, and nearby controls stay in place as state changes.
- With system touch sounds enabled on an Android emulator, verify silent ordinary actions, icon buttons, option rows, and bottom tabs with normal visual feedback. Check focus, reading order, and feedback on iOS. `test/widgets/app_buttons_test.dart` covers shared-control regressions.

Design references include [Apple's icon guide](https://developer.apple.com/design/human-interface-guidelines/icons), [Android accessibility defaults](https://developer.android.com/develop/ui/compose/accessibility/api-defaults), [Fluent 2 layout](https://fluent2.microsoft.design/layout), and [Fluent 2 iconography](https://fluent2.microsoft.design/iconography).
