# Row-driven selection and driver-update restore

Status: proposed, not started.
Written: 19 October 2026.

## Background

v1.0.2 added bulk actions to the Managed tab (plan 32, B02). A follow-up layout pass
(after v1.0.2) removed the extra header row they introduced. The actions now sit as
icon buttons at the end of the search row:

- **Repair** (`Icons.build_outlined` with a count badge), only when verified mismatches exist.
- **Enable all** (`Icons.done_all`): enables exclusions for every managed entry,
  including those hidden by search.
- **Select** (`Icons.checklist`): toggles selection mode.

While selecting, `BatchActionBar` appears above the list. It has a tri-state
select-all checkbox, "N selected", **Enable**, **Restore defaults** and a close button.

This works, but selection still starts from a button rather than from the rows.
**Enable all** is also easy to miss at the one moment it matters most: right after a
driver update wipes profile settings. That happened in practice: driver 61692 → 61742
cleared all nine managed exclusions.

## Goals

1. Start selecting directly from rows, using familiar desktop conventions: hover
   checkbox, Ctrl+click, Shift+click.
2. Keep select-all one click away (the bar's tri-state checkbox already does this).
3. Remove the **Select** icon once rows and the keyboard cover every way in.
4. After a driver update, offer a labelled **Restore N exclusions** action in the
   reconciliation banner.

## Non-goals

- No change to batch semantics, confirmation (`confirmProfileScope`) or the mutation
  services. All writes keep going through `runManagedBatch` and `BatchService`.
- No selection on the Detected or Defaults tabs.
- No change to the right-hand detail pane.

## Relevant code

| Area | File | Notes |
| --- | --- | --- |
| Row widget | `lib/widgets/rule_list_tile.dart` | `RuleListTile` is a `ConsumerWidget`. It already has `multiSelectMode`, `isChecked`, `onCheckedChanged` and `onLongPress`. The leading `_StatusDot` is 10px wide plus a 10px gap. Tap handling is in the `InkWell.onTap` near the top of `build`. |
| Managed list | `lib/widgets/managed_rules_tab.dart` | Builds tiles from `filteredManagedRulesProvider` (search-filtered, display order). `_toggleSelected` and `_enterMultiSelect` live here. |
| Selection state | `lib/providers/multi_select_provider.dart` | `multiSelectModeProvider`, `selectedRuleIdsProvider` (`Set<int>` of `ManagedRule.id`), `exitMultiSelect(ref)`. |
| Bulk actions | `lib/widgets/batch_action_bar.dart` | `runManagedBatch(context, ref, {enable, allManaged, repair})`, `repairableManagedRules`, `ManagedListActions` (search-row icons) and `BatchActionBar` (the selection bar, hidden unless selecting). |
| Search row and keys | `lib/widgets/left_pane.dart` | `_handleKeyEvent`: Ctrl+F focuses search; Esc clears search or exits selection. `ManagedListActions` is shown only when `selectedTabProvider == LeftPaneTab.managed`. |
| Banner | `lib/widgets/reconciliation_banner.dart`, `lib/models/reconciliation_result.dart` | `driverVersionChanged`, `rulesNeedingReapply`, `rulesOrphaned`, `warnings`. Lists only the parts that are non-zero. |
| Live values | `lastScanResultProvider` (`lib/providers/scan_provider.dart`) | `ScanResult.managedExeLiveValues[exePath]` is the observed DWORD, or null if unknown. `orphanedManagedRules`, `driftedManagedRules`, `unknownManagedPaths`. |
| Tests | `test/notification_layout_test.dart` | Finds **Enable all** by `Icons.done_all` and **Select** by `Icons.checklist`. Also checks keyboard entry to selection (focus the Select icon, then press Enter). Update both if the Select icon is removed. |

## Design

### 1. Leading selection slot

- Give Managed rows a fixed 24px leading slot. Today the dot is 10px plus a 10px gap,
  so the title moves about 4px right, once, for every row.
- The slot shows:
  - the status dot normally;
  - a checkbox while the pointer hovers the row (`MouseRegion`), when the row has
    keyboard focus, or while selection mode is on.
- The status colour must stay visible while selecting. Keep the dot to the right of
  the checkbox, as today in selection mode, or tint the checkbox border with the
  status colour. Pick one and keep it consistent.
- Showing or hiding the checkbox must never change the row's height or the title's
  x position.
- Add a `selectable` flag to `RuleListTile`, true only on the Managed tab. Detected
  and Defaults keep the plain dot.
- `RuleListTile` will need local hover state. Make it a `ConsumerStatefulWidget`, or
  wrap only the leading slot in a small stateful widget. Keep the existing
  `selectedRuleProvider.select(...)` rebuild optimisation (plan F-24).

### 2. Pointer interactions (Managed tab)

| Gesture | Not selecting | Selecting |
| --- | --- | --- |
| Click row | Show details (unchanged) | Toggle row (unchanged) |
| Click checkbox | Start selecting with that row checked | Toggle row |
| Ctrl+click row | Start selecting with that row checked | Toggle row |
| Shift+click row | Start selecting; select the range from the anchor (or the top row) to this row | Add the range from the anchor to this row |
| Long-press | Start selecting (unchanged) | n/a |

- Read modifiers with `HardwareKeyboard.instance.isControlPressed` and
  `isShiftPressed` inside `onTap`.
- Add `selectionAnchorIdProvider` (a `StateProvider<int?>`) next to the existing
  providers. Set it on every plain or Ctrl toggle. `exitMultiSelect` clears it.
- Ranges use the order of `filteredManagedRulesProvider`, so they only cover visible
  rows, which is what the user can see. If the anchor is hidden by search, treat the
  clicked row as the anchor.
- Shift+click adds to the selection and never removes from it (Explorer behaviour).

### 3. Keyboard

- Rows are already focusable through `InkWell`. On a focused Managed row:
  - **Space** toggles selection and starts selecting if needed;
  - **Shift+Space** extends the range from the anchor.
- **Ctrl+A** while focus is in the Managed list (not the search field) selects all
  visible rows. Handle it in `LeftPane._handleKeyEvent` only when
  `!_searchFocus.hasFocus`, so text select-all in the search box still works.
- **Esc** already exits selection; keep it.

### 4. Remove the Select icon

- Only after sections 1–3 are done and tested, remove the `Icons.checklist` button
  from `ManagedListActions`.
- Update `test/notification_layout_test.dart`: the keyboard path becomes "focus a row,
  press Space". The "Select visible" step becomes the bar's tri-state checkbox (it
  already uses it).
- If keyboard selection can't be made reliable, keep the icon. Discoverability and
  keyboard access (plan 32, B02 acceptance) come before saving 40px.

### 5. "Restore N exclusions" after a driver update

- Define "lost exclusions": managed rules where
  - `intendedValue == AppConstants.captureDisableValue`,
  - `intentKind` is `explicit` or `legacy` (never `restoreDefault`), and
  - the live value `managedExeLiveValues[exePath]` is not `captureDisableValue`,
    including orphaned explicit entries.
  Exclude rules in `unknownManagedPaths` whose value couldn't be read (null).
- Show the action when `driverVersionChanged` is true and the count is above zero.
  Put a `FilledButton` labelled **Restore N exclusions** before **Open Managed
  Profiles** in `ReconciliationBanner`.
- Pressing it calls `runManagedBatch` with exactly those rules. Add an optional
  `List<ManagedRule>? rules` parameter that takes precedence over the selection and
  `allManaged`. Confirmation still goes through `confirmProfileScope`, which lists
  shared profiles: the VEGAS rule, for example, now resolves to the wildcard
  `vegas*.exe` attachment on the shared "Magix VEGAS Pro" profile.
- Legacy rows enabled this way become `explicit` (the apply service already does
  this), so their **Review** chips clear after the follow-up scan.
- Adjust the banner text, e.g. "NVIDIA driver updated (old → new). 8 managed
  exclusions were cleared." Keep the existing missing and warning sentences.

## Acceptance criteria

- At 1280×720 (left pane about 426px), hovering a Managed row shows its checkbox
  without moving any text or changing row height. The same holds at 360px with 1.6×
  text scale.
- Ctrl+click, Shift+click and Space work as tabled above. Ranges never include rows
  hidden by search.
- Ctrl+A in the search field still selects the field's text. In the list it selects
  all visible rows.
- With the Select icon removed, every bulk action is still reachable by mouse and by
  keyboard alone.
- After a simulated driver-version change with wiped values, the banner offers
  **Restore N exclusions** with the correct N. Confirming enables exactly those rows,
  and their chips clear.
- No new floating overlays over the list: notifications keep using `NotificationArea`
  (see the gotchas below).
- `flutter analyze` is clean and `flutter test` passes.

## Tests to add

- `RuleListTile` hover: the checkbox appears on hover, and the title's `Rect` is
  identical before and after.
- Range selection: rows a–e with search off, click b, Shift+click d → {b, c, d}. With
  search hiding c → {b, d}.
- Ctrl+click toggling, and the anchor reset after `exitMultiSelect`.
- The Ctrl+A focus split (search field vs list).
- Banner: `ReconciliationResult` with `driverVersionChanged` plus a scan with wiped
  values → button shows the right count and runs a batch over exactly those rules.
  Use `MemoryDriver` and `MemoryRules` from `test/services/memory_driver.dart`, as in
  `test/legacy_review_test.dart`.

## Gotchas for the implementer

- `NotificationArea` is mounted in `MaterialApp.builder`, outside the Navigator.
  Widgets there have no `Overlay`, so `Tooltip` throws. Don't add tooltips to it.
- `flutter_test` renders text with a wide placeholder font, so threshold-based
  layouts that fit at runtime can overflow in tests. Prefer `OverflowBar`, `Wrap` or
  `Flexible` over width thresholds (see `BatchActionBar`).
- Don't run `dart format` on whole directories. Many files predate the tall formatter
  style; format only the files you change.
- Selection IDs are `ManagedRule.id` (`int?`); rows without an id can't be selected.
