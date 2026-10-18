# Bug fixes and driver reconciliation plan

Status: implementation complete; automated checks and read-only native verification passed. Live-driver mutation and manual desktop release checks remain below.
Reviewed: 15 September 2026.

## Scope and intended behavior

Fix notifications covering the Managed list, expose an obvious **Enable exclusions for all managed profiles** action, correct driver-change detection, and address related state/persistence bugs found during review.

“All adopted profiles” is interpreted as every profile in the Managed list, including profiles added through Add Program. Adoption itself remains a watch-only operation. A bulk enable action explicitly changes the driver. Search must not silently change the scope of an action labelled “all managed profiles.”

This plan supersedes conflicting assumptions in plan 31: a settings hash is not proof of a driver update; a missing setting is not proof of a missing profile; keeping a managed row must also apply when its driver profile is missing.

## Evidence and verification

- Existing suite: `flutter test` passed all **32 tests**.
- Five temporary diagnostic tests reproduced the current behavior, using mocked driver calls and widget layout tests. They confirmed notification overlap, batch-bar overflow at 360px, a false reset after adoption without a driver change, batch-disable persistence/deletion bugs, and a stale profile name after batch enable. These tests asserted the observed bugs, not the desired fixed behavior; they were removed after review.
- Reviewed Dart services, providers, UI, native bridge, existing tests, and bundled NVAPI header documentation. No NVIDIA settings were changed and no real driver update/reset was performed.
- Static analysis: `flutter analyze --no-pub` completed with **no issues found**.
- Other findings below are identified by code tracing. Native session freshness and failure recovery require integration verification against NVAPI before their runtime impact is considered reproduced.

## Findings

### B01 — P2: notifications overlap the final list item (reproduced)

[AppSnackbar.build](L:/repos/shadowplay_toggler/lib/widgets/app_snackbar.dart:51) uses floating bottom snackbars. [ManagedRulesTab](L:/repos/shadowplay_toggler/lib/widgets/managed_rules_tab.dart:36) has only four pixels of vertical list padding, and the shell reserves no notification space. A widget test scrolled to the last item and confirmed that its text rectangle overlaps the snackbar rectangle.

**Fix:** put transient notifications in a dedicated, measured layout area outside the scrollable panes, preferably a compact strip below the toolbar. Keep messages dismissible and preserve error details/retry actions. Do not solve this with a guessed fixed list-bottom padding: wrapped messages and display scaling change notification height. Combine success and restart advice into one message; the current notification service hides the current snackbar when the next is shown, and several actions immediately follow success with restart advice.

**Acceptance:** the last row remains visible and clickable while short, wrapped, actionable, or repeated notifications are shown. Verify all three tabs, minimum window size, and increased text scaling.

### B02 — P2: bulk enable is hidden and its controls overflow (reproduced)

[ManagedRulesTab](L:/repos/shadowplay_toggler/lib/widgets/managed_rules_tab.dart:53) exposes selection mode through long-press only. The batch bar is absent outside that mode. [BatchActionBar](L:/repos/shadowplay_toggler/lib/widgets/batch_action_bar.dart:138) places its count and all buttons in one Row; it overflows at a 360px pane width. Its [Select all](L:/repos/shadowplay_toggler/lib/widgets/batch_action_bar.dart:111) also selects hidden rows while search is active.

**Fix:** add a persistent Managed toolbar with “Enable exclusions for all…” and a discoverable “Select” control. Use wrapping/stacked controls at narrow widths. Distinguish “Select visible” from “all managed profiles,” display the number affected, and retain failed selections for retry. Reuse the corrected shared mutation service described in B05/B06 rather than adding another write implementation.

**Acceptance:** ordinary mouse and keyboard interaction can enable all managed profiles without long-press. The confirmation identifies all affected profiles, including hidden matches and shared-profile effects. An empty list disables the action; already-enabled profiles can be skipped after verified reads; failures show per-profile results.

### B03 — P1: ordinary app changes are reported as driver resets (reproduced)

[ReconciliationService](L:/repos/shadowplay_toggler/lib/services/reconciliation_service.dart:86) treats any changed hash as a DRS reset. [The hash](L:/repos/shadowplay_toggler/lib/services/reconciliation_service.dart:153) includes detected/default/drift/orphan buckets and profile/setting counts. Adopting an existing exclusion moves it out of the detected bucket while leaving the driver untouched. The diagnostic test reproduced a reset warning and one rule “needing reapply” even though that rule's live value already matched.

Other consequences of this logic:

- Normal add/remove/toggle operations and unrelated profile changes can also alter the hash.
- The reset branch counts **every managed rule**, including disabled and already-correct rules, as needing reapply.
- A driver update that preserves the hashed state is invisible: no driver version is queried.
- Raw setting values are omitted from the hash. Some external value changes leave it unchanged.
- A partial scan can change the hash and replace the baseline. A subsequent complete scan can then look like another reset.
- The new baseline is saved immediately. A reset warning may disappear at the following launch although unresolved rule issues remain.

**Fix:** separate three facts: actual driver-version change, observed per-profile drift, and incomplete/failed verification. Query the driver version and branch through the native bridge; the bundled SDK declares the query in [nvapi_lite_common.h](L:/repos/shadowplay_toggler/native/nvapi_sdk/nvapi_lite_common.h:432). A version change is informational and does not imply any rule needs repair. Independently compare every managed rule's intent against a fresh complete scan, including same-version DRS resets. Offer repair only for verified mismatches; preserve deliberate disabled/default intent. Do not claim a reinstall from settings changes alone.

Retire the current hash as an alert trigger. If a fingerprint remains for diagnostics, derive it from raw driver observations, independent of local ownership, with explicit format versioning. Never advance a complete baseline from an incomplete scan. First launch or migration establishes a baseline without claiming a driver change.

### B04 — P1: scanning conflates absent settings, missing profiles, and query failures

The [native scan](L:/repos/shadowplay_toggler/native/bridge.cpp:960) skips profiles whose exclusion setting is absent, before enumerating their apps. [ScanService](L:/repos/shadowplay_toggler/lib/services/scan_service.dart:230) then labels every unmatched managed entry orphaned. Clearing a non-predefined override can therefore turn an existing, intentionally inactive profile into an orphan/unknown on the next scan.

GetSetting/GetProfileInfo errors also omit rows; some enumeration errors are skipped without a warning. Consumers cannot reliably tell “absent” from “not read.” Basename matching adds another ambiguity: [the secondary index](L:/repos/shadowplay_toggler/lib/services/scan_service.dart:148) retains only one managed rule per basename/profile and the fallback is not restricted to bare-name driver attachments. Two full paths with the same filename can be mismatched, or only one of several managed aliases can be hydrated.

**Fix:** return profile/application inventory independently of whether the setting exists. Represent setting presence, value, source, attachment identity, and read outcome explicitly. Classify missing only from successful inventory; query errors remain unknown. Prefer exact Windows-normalized paths, use bare-name fallback only where the driver attachment is actually bare, and represent all managed aliases sharing that attachment. Report every skipped profile/app query and scan completeness.

**Acceptance:** absent setting on an existing profile is verified default/cleared, absent application is missing, and failed lookup is unknown. Cover bare attachments, duplicate basenames, case/slash variants, external profile renames, and multiple apps on one profile.

### B05 — P1: batch disable loses saved intent and can delete watched entries (reproduced)

[BatchService.batchDisable](L:/repos/shadowplay_toggler/lib/services/batch_service.dart:99) calls restoreDefault, which does not update intendedValue. [RemoveExclusionService](L:/repos/shadowplay_toggler/lib/services/remove_exclusion_service.dart:57) deletes missing entries even when removeFromLocalDb is false. The diagnostic test verified both behaviors. Single-row disable uses a separate path that persists zero and retains the row, so the two UI actions disagree.

**Fix:** route both single and batch actions through the same mutation service. Clearing an exclusion persists default/clear intent and preserves management even when the driver attachment has disappeared. Only explicit Unadopt removes management. Update the existing test that currently requires unconditional missing-row deletion.

### B06 — P1: batch enable retains an obsolete profile name (reproduced)

[BatchService.batchEnable](L:/repos/shadowplay_toggler/lib/services/batch_service.dart:53) records returned flags but ignores returned profileName. If enabling recreates or resolves a different profile, the local row retains the old name and the next scan cannot match it. The probe returned “New profile” from the driver and verified that “Old profile” was saved.

**Fix:** reuse the shared apply service and persist all verified identity metadata. Test profile recreation, external rename, reused predefined profiles, and partial local-DB failures after a successful driver write.

### B07 — P1: clear/default operations are displayed as definitively not excluded

The [native clear path](L:/repos/shadowplay_toggler/native/bridge.cpp:778) restores a predefined value where one exists. That value may itself exclude capture. Nevertheless, [the detail handler](L:/repos/shadowplay_toggler/lib/widgets/right_pane.dart:244) caches the requested boolean, and [the service](L:/repos/shadowplay_toggler/lib/services/managed_rule_actions_service.dart:100) records zero. The detail view also reduces every non-exclusion or unknown raw value to zero when showing “Current value.”

**Fix:** distinguish “our override is cleared” from “effective exclusion is inactive.” Return/read the effective state after writes. Preserve raw values, default/inherited source, and unknown status. Label default restoration accurately; do not promise it forces capture on. Use a persistent intent representation that distinguishes explicit DWORD override from restore-default behavior.

### B08 — P1: profile-wide changes update only one managed executable

The native bridge writes/deletes a setting on a profile, affecting every attached executable. The UI and service generally update just the selected exe. [Delete NVIDIA profile](L:/repos/shadowplay_toggler/lib/services/managed_rule_actions_service.dart:134) similarly deletes one local row after deleting the whole driver profile. Shared managed rows can retain contradictory intent, stale green badges, or obsolete profile references.

**Fix:** resolve affected attachments before mutation, show the scope, group bulk work by actual profile, and refresh every affected row afterward. Unadopt remains per managed entry. For explicit profile deletion, the confirmation should state that all corresponding managed entries will be removed; perform that cleanup transactionally after driver success and report local-persistence failures separately.

### B09 — P2: advanced edits bypass the shared live-state publication path

[AdvancedEditor apply/reset](L:/repos/shadowplay_toggler/lib/widgets/advanced_editor.dart:217) updates its private snapshot. It never refreshes profileExclusionStateProvider, so the list dot/main switch can disagree with the editor. Reset also skips persisted intent updates.

**Fix:** route advanced actions through the shared mutation/publication path, retain the actual DWORD, and persist restore-default intent. Invalidate cached profile indices after inventory changes; snapshot the selected identity and discard late results when selection changes. Test applying and resetting while switching rows.

### B10 — P2: adoption can accept a disappeared attachment or report an enable that never ran

[AdoptRuleService](L:/repos/shadowplay_toggler/lib/services/adopt_rule_service.dart:49) falls back to stale scan metadata even when findApplication returns found:false, and stores the scan's old value without verifying it. More seriously, [adoptAndAddExclusion](L:/repos/shadowplay_toggler/lib/services/adopt_rule_service.dart:102) returns early for an already-managed entry; [the UI housekeeping](L:/repos/shadowplay_toggler/lib/widgets/adopt_rule_button.dart:136) can still set its cached exclusion to true.

**Fix:** verify successful attachment resolution and current state before adoption. Make “adopt and enable” idempotent: already adopted must still execute/verify enable. Report partial adoption/application success explicitly and refresh providers even when only the adoption step succeeds.

### B11 — P1: rules import ignores the saved intended value

[Export](L:/repos/shadowplay_toggler/lib/services/rules_export_service.dart:48) serializes intendedValue, but [import](L:/repos/shadowplay_toggler/lib/services/rules_export_service.dart:123) always calls AddProgram.commit, which enables the exclusion. A disabled or custom-value rule is restored as enabled. Default file-existence checks also skip adopted bare executable names unless they happen to exist relative to the working directory.

**Fix:** round-trip explicit intent and attachment identity; handle driver-known bare-name entries separately from filesystem paths. Define existing-rule conflict behavior in the import preview. Version the format while continuing to read older exports; do not silently enable every imported rule.

## Native integration risks to verify

These have concrete suspicious paths but have not been reproduced against a real driver during this review.

1. **Stale session reads:** [NvapiNotifier](L:/repos/shadowplay_toggler/lib/providers/nvapi_provider.dart:28) opens/loads settings at initialization. [Scan worker](L:/repos/shadowplay_toggler/lib/services/bridge_gateway.dart:43) subsequently scans that same session without reloading it. Verify that an external Profile Inspector change becomes visible while the app stays open. Make fresh reads explicit, serialized with mutation/save operations; never reload in the middle of an unsaved write sequence.
2. **Failed writes leave dirty session state:** native apply/clear/delete can return after staging changes or failing SaveSettings without restoring a clean session. Verify whether a later operation can commit an earlier reported failure. Add failure injection and rollback/reload handling with explicit “outcome uncertain” reporting when persistence cannot be established.
3. **Error handling chooses a write target too freely:** apply treats every failed FindApplicationByName as absence and tolerates EXECUTABLE_ALREADY_IN_USE while retaining the candidate profile handle. Distinguish a verified miss from a lookup failure, and re-resolve the actual attachment before any write.
4. **Operation boundaries:** the gateway serializes individual calls, but advanced write/save sequences span multiple calls, and lifecycle methods still use raw BridgeFfi. Move complete native transactions and initialization/shutdown through one gateway. Invalidate cached indices and stale async results across session generations.

## Implementation sequence

### Phase 1 — Remove the immediate UI obstruction

- Implement the notification area and combine success/restart messages (B01).
- Add visible selection entry and responsive batch layout (B02).
- Add UI tests for last-row hit testing, 360px panes, multiline notifications, keyboard access, and scaled text.

This can ship separately; the new all-profiles write action should ship with Phase 3 so it uses corrected mutation semantics.

### Phase 2 — Establish trustworthy observations and reconciliation

- Add typed raw driver snapshot, attachment identities, read outcomes, scan completeness, and driver version/branch.
- Make fresh-session loading part of the serialized scan operation; handle failure without discarding the last verified state.
- Replace hash-based reset inference with per-rule comparison and a separate driver-version event (B03/B04).
- Publish the same snapshot to Managed, Detected, Defaults, details, and reconciliation. Startup currently fills Detected/live state but omits Defaults; avoid the optional second full scan merely to populate missing tabs.
- Retain actionable mismatch/unknown states across launches until resolved or explicitly dismissed as appropriate. Acknowledging a driver-version notice must not erase unresolved rule state.

### Phase 3 — Unify mutations and deliver enable-all

- Centralize enable, restore default, custom value, unadopt, and delete workflows with explicit operation scope (B05–B10).
- Track driver outcome separately from local-DB persistence outcome. Refresh observed state after partial success; retain recoverable user intent.
- Group writes by verified profile identity, persist all affected management metadata transactionally, and return per-profile outcomes.
- Add the all-managed action with clear scope/count, progress, operation-wide busy state, already-correct skips, and failed-item retry.
- Keep missing managed profiles recoverable; recreating exclusions uses the normal verified apply path.

### Phase 4 — Persistence and import compatibility

- Add an intent kind distinguishing restore-default from explicit DWORD, alongside attachment identity fields required by the new scan/mutation model.
- Bump the SQLite schema and export schema; migrate existing rows and read older exports (B11).
- Existing zero values are ambiguous: old single-disable and explicit advanced zero both use zero, while old batch-disable may still store the enable value. Preserve legacy data and mark ambiguous cases for review; a migration must not write guesses back to the driver.
- Test export/import with enabled, restored-default, legacy, custom DWORD, missing-file, bare-name, and already-managed entries.

### Phase 5 — Native failure recovery and final regression checks

- Resolve the integration risks above using injected failures plus a disposable NVAPI test profile or isolated test machine.
- Verify reload/modify/save failure behavior, attachment re-resolution, shared profiles, external edits while open, and driver-version changes with both preserved and missing rules.
- Run the complete Dart suite, analyzer, Windows build, and manual minimum-size/display-scaling checks.
- Update README/design docs to match actual adoption, bulk actions, default restoration, and reconciliation behavior. Current README describes reset recovery/status behavior that differs from the implementation.

## Required regression scenarios

| Scenario | Expected result |
| --- | --- |
| Adopt/unadopt with unchanged driver snapshot | No driver-change or reset warning |
| Driver version changes; managed values stay correct | Informational version notice, zero repairs |
| Same-version DRS reset | Verified affected rules offered for repair |
| An intentionally cleared rule is absent after reset | Preserve default intent; do not enable automatically |
| Incomplete scan / enumeration error | Unknown/read-error state, baseline retained |
| Existing profile has no exclusion setting | Default/cleared, not orphaned |
| Enable recreates a differently named profile | New identity persisted; next scan matches |
| Bulk clear encounters a missing attachment | Managed entry retained with default intent |
| Clear restores a predefined exclusion | Show effective exclusion and its predefined source |
| Two managed apps share one driver profile | One scoped mutation; both rows refresh consistently |
| Selected row changes during advanced lookup/write | No result or intent update applied to the wrong row |
| Driver save or local DB write fails | Accurate partial/uncertain outcome and recoverable state |
| Disabled/custom/bare-name entries are exported/imported | Intent and identity survive the round trip |
| Notification shown at end of list | Last row remains visible and can be clicked |
| Search active during bulk selection | Scope is explicit; hidden rows never included silently |

## Completion criteria

The three reported issues are fixed, bulk and individual actions agree, driver notices describe observed facts, and refresh/restart/import preserve user intent. All verified bugs above have regression coverage. Native integration checks and any remaining limitations are recorded before release.


## Implementation and validation — 17 September 2026

Implemented B01–B11 across the native bridge, services, persistence, providers, and UI:

- Notifications occupy measured layout space and queue without covering list rows. Managed has persistent enable-all and selection controls, wrapping at narrow widths; failed selections remain available for retry.
- Fresh driver inventory distinguishes absent settings, missing attachments, failed reads, and ambiguous identities. Reconciliation uses driver version/branch plus each saved intent; ownership changes no longer imply a reset. Startup publishes one observation to all tabs.
- Enable, restore-default, custom DWORD, repair, and import use the same verified mutation service. Shared managed entries update transactionally, missing entries remain managed, and recreated profile identities are saved. Ambiguous targets refuse writes; clearing a missing attachment cannot change an unrelated same-named profile's intent.
- Advanced operations retain their original target through selection changes, while publication updates all affected rows. Adoption verifies current attachment/value and already-managed adopt-and-enable still verifies/applies the exclusion.
- SQLite and export schema 2 preserve explicit DWORD versus restore-default intent and attachment identity. Old rows/exports remain legacy review items without automatic driver writes. Existing imports are skipped unchanged; conflicting shared repair/import intent is rejected.
- Native scans reload the session. Complete mutation/save/recovery sequences and lifecycle calls use the gateway lock; failed recovery invalidates the session. Native lookup errors are distinguished from absence and attachment conflicts re-resolve the actual profile.
- README and design documentation reflect the new behavior.

Validation:

- Full Flutter suite: **49 tests passed**, including real SQLite migration and rollback, shared-profile changes, persistence failures, injected native save/reload failure recovery, advanced-selection races, import compatibility, and scaled/narrow layout hit testing across all three tabs.
- `flutter analyze --no-pub`: **no issues found**.
- `flutter build windows --no-pub`: **passed**, including the native bridge. Output: `build/windows/x64/runner/Release/shadowplay_toggler.exe`.
- Read-only real NVAPI initialization/session/scan/shutdown succeeded against driver **61692 / r616_69**. Complete inventory: **7,976 profiles**, **13,164 inventory rows**, **11,803 absent-setting rows**, **zero read errors or warnings**, native scan duration **349 ms**. No NVIDIA settings were changed by this verification.
- `git diff --check`: passed.

Remaining release verification and limits:

- Exercise actual create/apply/clear/delete, shared-profile mutation, external Profile Inspector edits while open, and save/reload failures on a disposable profile or isolated machine. Failure recovery currently has injected gateway coverage, not live-driver failure injection.
- A real driver update/reinstall/reset was not performed. Version changes, preserved values, missing attachments, and incomplete scans are covered by simulated observations.
- Minimum-width and increased text scaling have automated widget coverage; manual Windows display-scaling and keyboard checks remain.
- Legacy intent is deliberately review-only because old stored values cannot reliably distinguish a deliberate default from an override or an old batch-clear persistence bug.
- Deletion conservatively refuses an externally renamed profile whose saved identity differs; explicitly applying/reviewing that entry refreshes its saved identity before deletion.

The finding descriptions and line links above document the pre-fix review and may no longer identify the same lines in the current implementation.

## Release review — 18 October 2026

Reviewed the unreleased changes against v1.0.1, including native transactions,
scan classification, reconciliation, shared-profile persistence, import/export,
and UI publication. Additional findings corrected for v1.0.2:

- An absent setting was classified as matching an explicit zero DWORD. Scans now
  require a present setting when comparing explicit intent, allowing repair to
  restore the missing zero override.
- Adopt All cleared failed entries from Detected and did not hydrate newly
  managed live state. It now refreshes classification after partial success and
  holds the operation-wide busy flag until publication completes.
- Leaving Settings during an import could access a disposed widget and leave
  global busy flags set. Import/export now release their own captured flags;
  export no longer clears another operation's mutation flag.
- The build script printed an installer filename without the actual `-windows`
  suffix. Its completion output now matches the Inno Setup output.

Regression tests reproduced the first three findings before their fixes.
Live-driver mutation/failure injection, real driver reinstall/reset, and manual
desktop scaling checks remain outside this automated review, as recorded above.

Release validation:

- Full suite: **52 tests passed**. Static analysis: **no issues found**.
- `git diff --check`: passed.
- `scripts/build_windows.bat`: passed in a verified source snapshot under
  `build/v102`, avoiding running processes that locked the original build output.
  The native bridge, Flutter release, portable ZIP, and Inno Setup installer built
  successfully. The packages were copied into the repository's `dist` folder.
- App binary reports `1.0.2+2`; installer reports product version `1.0.2`.
  SHA-256 comparisons verified the packaged executable, bridge DLL, and AOT bundle
  against the new build output.

## Local startup correction — 18 October 2026

The initial v1.0.2 package failed to open with a database marked schema version 1
that already contained `intent_kind` and `attachment_path`. The duplicate-column
exception happened before `runApp`, leaving an invisible process. This case was
missed by the initial review's clean-v1 migration fixture.

- Migration now checks existing columns and adds only missing fields. Existing
  intent, attachment identity, rule values, and settings are retained.
- Startup renders a first frame while initialization is pending. Native-library
  and database failures now show diagnostic details in a window.
- Three partial-schema migration regressions reproduced the duplicate-column
  failures before the fix. Three startup-widget tests cover pending, synchronous
  failure, asynchronous failure, and successful initialization.
- A copy of the actual database migrated from version 1 to 2 with all nine
  managed rules and all app-state rows unchanged. Full suite: **58 tests passed**;
  static analysis: **no issues found**.
- The Windows build, portable ZIP, and installer were rebuilt locally as
  `1.0.2+3`. A diagnostic copy of the release executable, using an as-invoker
  manifest solely to permit non-elevated testing, opened a visible window and
  completed NVAPI initialization and a read-only scan of 7,993 profiles.
  The actual database advanced to version 2 with all nine managed rows unchanged.
  Shipped binaries retain their original administrator manifest.
- Per user preference, the correction is local; the pushed commit and v1.0.2 tag
  were not rewritten.
