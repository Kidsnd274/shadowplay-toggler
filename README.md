<div align="center">

<img src="assets/icon/app_icon.png" alt="ShadowPlay Toggler icon" width="128" height="128" />

# ShadowPlay Toggler

**Stop NVIDIA's overlay from treating your desktop apps like games.**

Windows utility for managing per-application NVIDIA capture
exclusions — no more hunting through NVIDIA Profile Inspector.

[![Platform: Windows](https://img.shields.io/badge/platform-Windows%2010%2B-0078D6?logo=windows&logoColor=white)](#requirements)
[![GPU: NVIDIA](https://img.shields.io/badge/GPU-NVIDIA-76B900?logo=nvidia&logoColor=white)](#requirements)
[![Built with Flutter](https://img.shields.io/badge/built%20with-Flutter-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![License](https://img.shields.io/badge/license-see%20below-lightgrey)](#license)

</div>

---

## Why ShadowPlay Toggler?

NVIDIA's overlay and capture stack (NVIDIA Share / Instant Replay /
ShadowPlay / Overlay) sometimes mistakes normal desktop applications —
**SignalRGB, OBS, Paint.NET, Discord**, etc. — for games. When that happens
it can hijack hotkeys, start recording the wrong window, or cause random
stutters.

The official workaround is to edit an undocumented NVIDIA Driver Settings
(DRS) flag (`0x809D5F60`) with tools like NVIDIA Profile Inspector. That's
error-prone, easy to forget about, and gets wiped by driver reinstalls.

**ShadowPlay Toggler makes this a one-click job** and keeps track of
everything you've changed so you never lose your setup.

## Features

- **One-click exclusions** — drop in an `.exe` (or drag-and-drop) and it's
  instantly excluded from NVIDIA capture/overlay.
- **Managed rules list** — see every app you've excluded, with live status
  dots showing whether the driver still agrees with you.
- **Detect existing rules** — discover overrides already on your driver
  (left there by Profile Inspector, old installs, etc.) and adopt them
  into the app with one click.
- **NVIDIA defaults view** — browse the predefined NVIDIA profiles that
  already carry the capture-exclusion flag, for reference.
- **Restore default** — clears your override while retaining the managed
  entry. NVIDIA's effective default can still exclude capture.
- **Startup reconciliation** — every time you launch, the app checks the
  driver against your saved rules and tells you if anything drifted or got
  is missing. Actual driver-version changes are reported separately.
- **Backup & restore** — export your entire DRS configuration to a file
  and import it back later (uses NVIDIA's own save/load APIs).
- **Batch actions** — enable or disable multiple rules at once.
- **No telemetry, no network calls** — everything is local.

## Requirements

- **Windows 10 or newer** (NVAPI is Windows-only).
- An **NVIDIA GPU** with a recent NVIDIA driver installed.

That's it — no runtime to install, no admin rights needed.

## Installation

Grab the latest release from the
[**Releases page**](../../releases), unzip it anywhere, and run
`shadowplay_toggler.exe`.

> Prefer to build from source? See [Building from source](#building-from-source) below.

## Usage

1. **Launch the app.** It'll scan your driver on startup and show anything
   it already knows about.
2. **Add an app to exclude:** click *Add Program*, pick an `.exe` (or drag
   it onto the window). The exclusion is applied to the driver
   immediately.
3. **Adopt existing rules:** if you've used Profile Inspector before,
   switch to the *Detected Existing Rules* tab and click *Adopt* on
   anything you want the app to manage going forward.
4. **Restore default:** toggle off or choose *Restore defaults*. The app
   keeps watching the entry. NVIDIA's default may still exclude capture.
   Use *Unadopt* to stop watching without changing the driver.
5. **Enable all:** the Managed toolbar explicitly includes all managed entries,
   even when search hides some. Review the affected profiles in the confirmation.
6. **Back up:** use the full DRS backup for driver configuration, or export the
   managed list as JSON to preserve intent and attachment identity.

After a driver change or refresh, **Repair** applies only verified
mismatches. Disabled/default intent and custom DWORDs are preserved; legacy
intent requires review. A driver-version change alone never triggers repair.

## How it compares

| | ShadowPlay Toggler | NVIDIA Profile Inspector | GeForce Experience |
|---|:---:|:---:|:---:|
| Per-app capture exclusion | Yes | Yes (manual) | No |
| Tracks which rules are yours | Yes | No | n/a |
| Detects driver resets / drift | Yes | No | n/a |
| One-click adopt existing rules | Yes | No | n/a |
| Safe rollback (restore default) | Yes | Partial | n/a |
| DRS backup / restore | Yes | Yes | No |

## FAQ

**Is this safe? Will it break my driver?**
It only touches a single, well-known DRS setting per profile, and removing
a rule uses NVAPI's *restore default* path rather than writing a guessed
value. Nothing the app does is outside what Profile Inspector can already
do.

**My rules disappeared after a driver update — did the app lose them?**
No. Clean driver installs can wipe DRS. The app keeps its own record of
your rules and, on next launch, detects the reset and offers a one-click
re-apply.

**Where is the local database stored?**
The app stores its SQLite database at `%appdata%\com.kidsnd274.shadowplay_toggler\ShadowPlay Toggler`. This is where your managed exclusion rules and app state are persisted.

**Does this work on AMD / Intel GPUs?**
No — NVAPI is NVIDIA-only.

**Does it send anything over the network?**
No. Everything is local: a small SQLite file in your app data folder and
direct NVAPI calls on your machine.

## Screenshots

> Coming soon — drop PNGs into `docs/screenshots/` and reference them here.

## Reporting bugs & requesting features

Please open an issue on this repository. Include:

- Your Windows version and NVIDIA driver version.
- What you were doing and what happened.
- Any error message shown by the app (the snackbar / error dialog text).

For bugs in **NVAPI itself**, use the
[NVAPI Developer Forum](https://forums.developer.nvidia.com/c/developer-tools/other-tools/nvapi/).

---

# For developers

Everything below is aimed at people hacking on ShadowPlay Toggler itself.
If you just want to *use* the app, you can stop reading here.

## Table of contents

- [Repository architecture](#repository-architecture)
- [Functionality overview](#functionality-overview)
- [What "reconciliation" means](#what-reconciliation-means)
- [Building from source](#building-from-source)
- [Adding a feature](#adding-a-feature)
- [Updating the NVAPI SDK submodule](#updating-the-nvapi-sdk-submodule)
- [License](#license)

## Repository architecture

The app is a Flutter Windows desktop UI talking over `dart:ffi` to a thin
C++ bridge DLL that wraps NVAPI.

```
shadowplay_toggler/
├── lib/                       # Flutter app (Dart)
│   ├── main.dart              # Entry point + global error handlers
│   ├── app.dart               # MaterialApp + theme
│   ├── screens/               # Top-level screens
│   ├── widgets/               # UI components (left/right pane, dialogs, …)
│   ├── providers/             # Riverpod providers (state wiring)
│   ├── services/              # Business logic (scan, reconcile, backup, …)
│   ├── models/                # Plain-data DTOs
│   ├── constants/             # Theme, setting IDs, status enums
│   └── native/
│       └── bridge_ffi.dart    # dart:ffi bindings for shadowplay_bridge.dll
├── native/                    # C++ native bridge
│   ├── CMakeLists.txt         # Builds shadowplay_bridge.dll
│   ├── bridge.h               # Public C ABI consumed by Dart FFI
│   ├── bridge.cpp             # NVAPI integration
│   └── nvapi_sdk/             # NVAPI SDK (git submodule, see below)
├── windows/                   # Flutter Windows runner (auto-generated + tweaks)
├── plans/                     # Per-feature implementation plans
├── test/                      # Dart tests
├── design.md                  # Long-form design doc
└── pubspec.yaml
```

The runtime data flow:

```
Flutter UI (Dart)
      │   Riverpod providers
      ▼
Services (scan_service, reconciliation_service, backup_service, …)
      │
      ▼
bridge_ffi.dart  ── dart:ffi ──▶  shadowplay_bridge.dll
                                          │
                                          ▼
                                  NVAPI (nvapi64.lib + driver)
                                          │
                                          ▼
                                  NVIDIA DRS profiles / settings
```

Two **sources of truth** coexist:


| Source              | Owns                                    | Where it lives                               |
| ------------------- | --------------------------------------- | -------------------------------------------- |
| NVIDIA driver (DRS) | Current effective profile/setting state | The driver's own database                    |
| Local SQLite DB     | User intent for app-managed rules       | `%appdata%\com.kidsnd274.shadowplay_toggler\ShadowPlay Toggler` |


The local DB only stores *managed* metadata (exe path, intended value,
previous state, timestamps). The driver is always re-queried for current
state — see [reconciliation](#what-reconciliation-means).

The full design is in [`design.md`](design.md).

### Native bridge surface

`native/bridge.h` exposes a small, stable C ABI. Highlights:

- **Lifecycle:** `bridge_initialize`, `bridge_shutdown`, `bridge_is_initialized`
- **DRS session:** `bridge_create_session`, `bridge_load_settings`,
  `bridge_save_settings`, `bridge_destroy_session`, `bridge_open_session`
- **Enumeration:** `bridge_get_all_profiles_json`,
  `bridge_get_profile_apps_json`, `bridge_find_application`,
  `bridge_get_base_profile_apps_json`
- **Settings:** `bridge_get_setting`, `bridge_set_dword_setting`,
  `bridge_delete_setting`, `bridge_restore_setting_default`,
  `bridge_create_profile`, `bridge_add_application`,
  `bridge_apply_exclusion`, `bridge_apply_dword`, `bridge_clear_exclusion`,
  `bridge_delete_profile`
- **Scan:** `bridge_scan_exclusion_rules` (single-crossing full DRS walk)
- **Backup:** `bridge_export_settings`, `bridge_import_settings`,
  `bridge_get_default_backup_path`

Functions returning `const char*` JSON allocate on the heap; the caller
**must** free them via `bridge_free_json`. Two functions
(`bridge_get_error_message`, `bridge_get_default_backup_path`) return
pointers into static buffers and **must not** be freed.

## Functionality overview


| Feature                  | Where                                                                                     |
| ------------------------ | ----------------------------------------------------------------------------------------- |
| Add program to exclusion | `lib/services/add_program_service.dart` → `bridge_apply_exclusion`                        |
| Remove exclusion         | `lib/services/remove_exclusion_service.dart` → `bridge_clear_exclusion`                   |
| Adopt detected rule      | `lib/services/adopt_rule_service.dart`                                                    |
| Batch enable/disable     | `lib/services/batch_service.dart`                                                         |
| Full DRS scan            | `lib/services/scan_service.dart` → `bridge_scan_exclusion_rules` (runs on a Dart isolate) |
| Startup reconciliation   | `lib/services/reconciliation_service.dart`                                                |
| Backup / restore         | `lib/services/backup_service.dart` → `bridge_export_settings` / `bridge_import_settings`  |
| Local persistence        | `lib/services/database_service.dart` (sqflite_common_ffi)                                 |
| Rules export             | `lib/services/rules_export_service.dart`                                                  |
| Notifications / errors   | `lib/services/notification_service.dart` + `lib/widgets/error_*` / `app_snackbar.dart`    |


## Reconciliation and saved intent

Every launch performs one fresh, serialized DRS scan for all three tabs. The
scan inventories applications even when their profile has no exclusion setting.
A missing setting means default behavior; a missing attachment is reported only
from a complete inventory. Failed reads remain unknown.

Driver version and branch come from `NvAPI_SYS_GetDriverAndBranchVersion`.
A version change is informational. Adoption, unadoption, ordinary writes, and
unrelated profile changes never imply a driver reinstall. The old settings hash
is no longer an alert trigger. Incomplete scans do not advance the verified
baseline, and unresolved rule issues are recomputed at each refresh and launch.

Saved intent distinguishes an explicit DWORD from restoring the NVIDIA default.
Restoring default can leave capture excluded if NVIDIA's predefined value does
so. The details view shows the observed raw value and source. Migration to SQLite
schema 2 preserves old DWORDs and marks their intent as legacy for review; it
never writes migration guesses to NVIDIA. Open a legacy entry and choose
**Keep current setting** to save what the driver has now (no driver write), or
use the toggle to change it.

Next to the search field, the Managed tab offers **Enable all** (double-check icon),
**Select** (checklist icon) and, when there are verified mismatches, **Repair**.
Enable-all includes entries hidden by search; the selection bar's checkbox
selects only the current matches. Batch and delete confirmations
list every affected profile with all attached applications. Single-entry toggles
and edits verify the scope first but only ask for confirmation when the profile
is shared with other applications. Controls wrap at narrow widths; failed entries
remain selected for retry.

Enable, restore-default, and advanced DWORD writes share one mutation service.
It verifies before and after writes, groups shared-profile batch work, saves all
affected local rows transactionally, and publishes observed state independently
of selection. A missing attachment remains managed when clearing its override.
Only Unadopt (or explicit deletion of the entire NVIDIA profile) removes management.
Profile deletion also removes all corresponding managed entries after driver success.

Schema 2 JSON exports include intent and attachment identity. Imports preserve
existing managed entries and reject conflicting intent on shared profiles.
Driver-known bare executable names do not need a local file. Older exports are
accepted for review without automatic driver writes. The preview explains these
choices before import.

Notifications occupy measured layout space above the panes, with dismiss and
error-detail/retry actions. Success and restart advice share one message.

Each driver mutation holds one bridge lock across reload, modification, save,
and recovery reload. Failed recovery discards the session and reports an uncertain
outcome. Local persistence failures are reported separately; retrying the action
can record already-verified driver state without another write.

See [plan 32](plans/32-bug-fixes-and-driver-reconciliation.md) for validation and
remaining real-driver integration checks.

## Building from source

### Toolchain

- Flutter SDK `^3.11.1` (see [`pubspec.yaml`](pubspec.yaml)).
- A C++17-capable MSVC toolchain — `flutter run -d windows` will use
  whatever Visual Studio Build Tools you have configured for Flutter
  desktop.
- CMake 3.14+ (bundled with recent Visual Studio installs).

### 1. Clone with submodules

```powershell
git clone https://github.com/<your-fork>/shadowplay_toggler.git
cd shadowplay_toggler
git submodule update --init --recursive
```

If you already cloned without `--recursive`, just run the second command
on its own.

> **Heads-up:** the `.gitmodules` entry currently uses Windows-style
> backslashes in `path`. On a fresh clone Git will still create the working
> tree under `native/nvapi_sdk/`, but `git submodule status` may not list
> it until you've run `git submodule update --init` at least once.

### 2. Verify Flutter is set up for Windows desktop

```powershell
flutter doctor
flutter config --enable-windows-desktop
```

Make sure the Visual Studio toolchain row in `flutter doctor` is green.

### 3. Install Dart dependencies

```powershell
flutter pub get
```

### 4. Build & run

```powershell
flutter run -d windows
```

This drives CMake through the Windows runner, which compiles
`native/bridge.cpp` against the headers in `native/nvapi_sdk/` and links
`native/nvapi_sdk/amd64/nvapi64.lib` to produce `shadowplay_bridge.dll`.
Dart loads that DLL at startup via
[`bridge_ffi.dart`](lib/native/bridge_ffi.dart).

### 5. Run the tests

```powershell
flutter test
```

### Common build issues

- **`shadowplay_bridge.dll` not found at runtime** — usually means CMake
  didn't pick up the new bridge sources. Run
  `flutter clean && flutter pub get && flutter run -d windows`.
- **Linker errors mentioning `NvAPI_*`** — the NVAPI submodule probably
  isn't checked out, or `amd64/nvapi64.lib` is missing. Run
  `git submodule update --init`.
- **NVAPI returns "library not found" at startup** — the user's machine
  doesn't have an NVIDIA driver installed; the app will surface the error
  via `NotificationService` and fall back to read-only behaviour.

## Adding a feature

The repo follows a "plan first, then implement" workflow. Existing plans
live in [`plans/`](plans) and are numbered (e.g.
`26-startup-reconciliation.md`).

A typical loop:

1. **Write a plan** under `plans/NN-short-name.md`. Cover scope,
   user-visible behaviour, native bridge changes (if any), data-model
   changes, error handling, and testing.
2. **Touch the native bridge first** if the feature needs new NVAPI calls:
   - Add the C ABI in `native/bridge.h` (extern "C", `BRIDGE_API`).
   - Implement in `native/bridge.cpp`. Anything returning JSON must be
     allocated such that it can be freed via `bridge_free_json`.
   - Mirror the binding in `lib/native/bridge_ffi.dart`.
3. **Add a service** under `lib/services/` that owns the workflow.
   Services should be unit-testable without Flutter.
4. **Add (or extend) a Riverpod provider** under `lib/providers/` to wire
   the service into the UI.
5. **Build the UI** under `lib/widgets/` (or a new screen under
   `lib/screens/`). Reuse existing primitives (`RuleListTile`,
   `ConfirmationDialog`, `AppSnackbar`, …) where possible.
6. **Persistence** — if you need to read or write local state, go through
   `DatabaseService` and add a repository under `lib/services/` (e.g.
   `managed_rules_repository.dart`). Don't hit sqflite directly from
   widgets.
7. **Tests** — add unit tests under `test/` for new services and any
   tricky widget logic. Mock the bridge through `NvapiService`.
8. **Manual smoke test** — run `flutter run -d windows`, exercise the
   feature, then confirm startup reconciliation still passes.

### Coding conventions

- Lints come from `flutter_lints` (see `analysis_options.yaml`); fix
  warnings before sending a PR.
- Keep the native bridge ABI **append-only** — add new functions rather
  than changing signatures. The DLL is loaded by exact symbol name.
- All NVAPI calls happen on the main thread inside the DLL. DRS scans run
  on a Dart isolate (see `ScanService`); never block the UI thread on
  NVAPI.
- JSON returned from the bridge is documented inline above each function
  in `bridge.h`. Update the comment when you change the shape.

## Updating the NVAPI SDK submodule

The NVAPI SDK is wired in as a git submodule:

```ini
# .gitmodules
[submodule "native/nvapi_sdk"]
    path  = native/nvapi_sdk
    url   = https://github.com/NVIDIA/nvapi
```

NVIDIA publishes new SDK drops periodically (the upstream repo mirrors
what ships on the developer portal). To pull a newer version into this
repo:

### 1. Make sure the submodule is initialized

```powershell
git submodule update --init --recursive
```

### 2. Fast-forward the submodule to a newer commit

```powershell
cd native/nvapi_sdk
git fetch origin
git checkout main          # or the tag/branch you want, e.g. R555
git pull --ff-only
cd ../..
```

If you want a *specific* tagged release instead of the tip of `main`,
list tags first:

```powershell
git -C native/nvapi_sdk tag --list | sort
git -C native/nvapi_sdk checkout <tag>
```

### 3. Sanity-check the files the bridge actually uses

After the checkout, confirm these still exist (paths relative to
`native/nvapi_sdk/`):

- `nvapi.h`
- `nvapi_lite_common.h`
- `NvApiDriverSettings.h`
- `NvApiDriverSettings.c`
- `nvapi_interface.h`
- `amd64/nvapi64.lib`
- `License.txt`

If NVIDIA reorganized the layout, update `native/CMakeLists.txt`
(`target_include_directories` and `target_link_libraries`) to match.

### 4. Rebuild the native bridge

```powershell
flutter clean
flutter pub get
flutter run -d windows
```

NVAPI's ABI is generally stable across driver versions, but occasional
struct revisions happen. If linking fails, the symbol named in the linker
error tells you which `NVAPI_INTERFACE` entry in `nvapi_interface.h`
changed.

### 5. Smoke-test the app

Verify that:

- Startup reconciliation completes without a fatal error.
- "Add Program" → exclusion round-trip still works.
- A full DRS scan returns the expected counts.

### 6. Commit the bump

The parent repo records the submodule by commit SHA, so the only diff in
the parent is the gitlink update:

```powershell
git add native/nvapi_sdk
git commit -m "Update NVAPI SDK submodule to R<version>"
```

Keep this in a **dedicated commit** so it's easy to review and revert.

### Notes

- **Do not edit files inside `native/nvapi_sdk/` in place.** They are
  owned by the upstream submodule and any local edits will be wiped on
  the next `git submodule update`.
- The capture-exclusion setting we rely on (`0x809D5F60`,
  value `0x10000000`) is **not** documented in the SDK. It is
  community-identified, so always re-test the exclusion round-trip after
  a bump.

## License

- The **NVAPI SDK** files under `native/nvapi_sdk/` are © NVIDIA and
  licensed per [`native/nvapi_sdk/License.txt`](native/nvapi_sdk/License.txt).
  They are vendored read-only via the git submodule.
- The **rest of this repository** (Flutter app, native bridge,
  documentation) is part of ShadowPlay Toggler.

For project bugs, comments, and feature requests, open an issue in this
repository. Bug reports against NVAPI itself should go to the
[NVAPI Developer Forum](https://forums.developer.nvidia.com/c/developer-tools/other-tools/nvapi/).
