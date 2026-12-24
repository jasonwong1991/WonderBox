# Distribution and API Boundaries

Reference policy: [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) and [required-reason API documentation](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api). The capability split below was last checked on 2026-08-02.

## Capability Matrix

| Capability | API | App Store | Direct |
| --- | --- | --- | --- |
| CPU and memory status | Mach host statistics | Yes | Yes |
| Optional menu-bar CPU/RAM percentages | Read-only Mach counters; app-owned 3-second sampler | Yes | Yes |
| Optional menu-bar system power (default off) | Read-only SMC PSTR; no IOReport subscription | No | Sensor-dependent |
| Memory categories, swap, pressure level | Mach host statistics, `sysctl` | Yes | Yes |
| Per-app memory ranking | `libproc` rusage, `NSRunningApplication` | Sandbox-limited | Yes |
| Memory-pressure broadcast and file-cache purge | Fixed-command helper daemon (`memory_pressure -S`, `purge`) | No | Yes |
| Disk and file sizes | Foundation URL resources | Yes, inside sandbox grants | Yes |
| Network throughput | `getifaddrs` | Yes | Yes |
| Battery status | IOKit Power Sources | Yes | Yes |
| Thermal pressure | `ProcessInfo.thermalState` | Yes | Yes |
| Prevent idle sleep | IOKit power assertions | Yes | Yes |
| User-selected app removal | `NSOpenPanel`, `FileManager.trashItem` | Yes | Yes |
| Broad cache cleanup | Foundation file APIs | Sandbox-limited | Yes |
| Full Disk Access onboarding | System Settings privacy pane | No | Yes, user-controlled |
| `/Library/Caches` cleanup | Fixed-command maintenance helper | No | Yes |
| Empty user Trash | Foundation file APIs | Sandbox-limited | Yes |
| System/CPU/GPU power and session charts | Optional IOReport Energy Model + read-only SMC power keys | No | Hardware-dependent; no elevation |
| Individual CPU/GPU temperatures | Read-only AppleSMC catalog | No | Hardware-dependent |
| Finder uninstall watcher | Opt-in `SMAppService.loginItem`, directory metadata and bookmarks | No | Yes |
| Scheduled cache cleanup | Opt-in in-process timer; identified idle-app caches only | Sandbox-limited | Yes |
| Fan read/write | AppleSMC user client | No | Hardware-dependent |
| Check/download releases | GitHub HTTPS endpoints, URLSession, SHA-256 | Use Store updates instead | Yes; no automatic installation |
| Local diagnostic logs/export | Bounded JSONL, user-selected ZIP | Sandbox-local storage | Yes; no automatic upload |

## App Store Profile

1. Create an Xcode macOS app target with bundle identifier `com.wondercraft.WonderBox`.
2. Enable App Sandbox and user-selected read/write access with `WonderBox-AppStore.entitlements`.
3. Exclude `CSMC`, both privileged helpers, `WonderUninstallWatcher`, system-cache cleanup, and the fan write controls from the Store target. The direct-release updater is hidden and disabled in sandboxed builds; use Store updates.
4. Use security-scoped bookmarks for folders explicitly selected by the user.
5. Keep `PrivacyInfo.xcprivacy` in the application resources.
6. Archive, validate, notarize, and run App Store Connect privacy checks.

## Direct Profile

`scripts/package_app.sh` produces the Direct profile. Production releases should replace ad-hoc signing with a Developer ID Application identity, harden the runtime, notarize the archive, and staple the ticket. The shared helper (protocol v6) is reached over a root-owned Unix socket and verifies the caller's audit-token signing identity and authorizing user ID. It accepts fixed fan and memory-maintenance commands and restricted Trash requests, never arbitrary shell commands. The app reinstalls the helper with administrator authorization when its protocol or the app's signing identity changes.

The Direct app may guide users to the macOS Full Disk Access pane. Permission remains user-controlled; WonderBox only probes whether a protected file can be opened and does not read its contents. Sandboxed builds suppress this onboarding and retain user-selected directory access.

AppleSMC behavior varies by machine. Macs without an exposed writable SMC remain in automatic mode and the UI reports the capability as unavailable.

### Privileged helper privacy attribution

The v6 daemon declares `AssociatedBundleIdentifiers = [com.wondercraft.WonderBox]` in its launchd plist, following [Apple's guidance on responsible code](https://developer.apple.com/forums/thread/678819). Its Mach-O contains an `__TEXT,__info_plist` section with the stable helper identifier. Packaging signs the helper first and writes its actual designated requirement into the app's `SMPrivilegedExecutables` dictionary before signing the main app. This ownership metadata is separate from—and does not replace—the root-owned, UID-bound client authorization and audit-token signature validation.

The protocol bump forces previously installed v5 daemons and launchd plists through the existing administrator-approved upgrade path. Privacy denial does not itself trigger a reinstall or another password prompt. No TCC databases, privacy approvals or system security settings are modified. Ad-hoc signing still changes the app's identity between builds; this fix does not make those identities stable.

The v6 metadata was **not sufficient** on the development machine: the installed daemon still received `EPERM` opening the user's Trash, while the main app had privacy access. Do not treat this metadata as a verified TCC permission fix.

Uninstall now tries `FileManager.trashItem` first, then batches only failures through Finder’s `delete` Apple event (Move to Trash). `NSWorkspace.recycle` was also tested with root-owned samples and returned Cocoa 513, so it is not used as the fallback. Paths are passed as typed Apple-event descriptors, never interpolated into script source; serialized execution stays off the UI thread. Finder handles its own authentication. The existing `NSAppleEventsUsageDescription` now covers moving selected files as well as Trash sizing/emptying. It does not install or call the root daemon for uninstall. The Finder request acknowledgement and source existence are checked, partial success is retained, and cancellation never triggers another privileged attempt. The UI presents the actual system error, not an inferred missing Full Disk Access grant; error -1743 offers Automation settings, and a timeout (-1712) warns that Finder may still be working. Diagnostics retain counts and numeric errors, not filenames or descriptions. The helper's restricted Trash protocol remains available for compatibility, with unchanged authentication and path protections.

`swift test` uses injected system callbacks and never displays authentication dialogs. After explicit user approval, run `zsh scripts/test_system_trash.sh` for real-system verification: it creates uniquely named disposable root-owned app bundles, reproduces the ordinary API's permission failure, then invokes the production system Trash path. It leaves successful test bundles recoverable in the user's Trash and never targets installed apps or empties the Trash. Test macOS 14 and current macOS separately before publishing.

When WonderBox is active, the Finder fallback first calls the macOS 14 cooperative activation API (`yieldActivation`), then sends Finder `activate` immediately before `delete`. It does not activate Finder again after the authentication dialog appears or reactivate WonderBox when the operation finishes. If the user switched to another app during the initial file operation, it does not take that app's focus. This is a focus handoff, not a change to Finder's authentication policy or a cached administrator credential. Unit tests cover the handoff decision and script ordering; confirming that Touch ID works without clicking the dialog requires an interactive test from a foreground WonderBox window.

## Update release contract

Use a stable semantic-version tag (`vMAJOR.MINOR.PATCH`), publish `WonderBox-MAJOR.MINOR.PATCH.zip` and include its SHA-256 in `SHA256SUMS`. Mark the release Latest only after the ZIP and checksums are uploaded. The updater uses the [latest-release API](https://docs.github.com/en/rest/releases/releases#get-the-latest-release); API `assets[].digest` is preferred, with `SHA256SUMS` as a fallback. On REST quota errors, the official `releases/latest` redirect plus archive HEAD and checksum requests supply the same information. Draft/prerelease versions, foreign URLs, oversized assets (over 200 MiB), invalid hashes and downgrades are rejected.

The current downloads remain ad-hoc signed; SHA-256 checks transfer integrity against GitHub's metadata, not independent publisher authenticity. Downloaded archives retain normal quarantine provenance. No application replacement, helper authorization changes or Gatekeeper changes are performed by the updater.


## 1.0 login item packaging and acceptance

`WonderUninstallWatcher.app` is embedded at `WonderBox.app/Contents/Library/LoginItems/` and signed **before** the parent app. Its identifier must match `com.wondercraft.WonderBox.UninstallWatcher` in `SMAppService.loginItem`. Unlike the fan/maintenance helper, this is an unprivileged, optional per-user login item. Never register it during packaging or silently turn on automatic cleanup. When using Developer ID, sign all nested code with the distribution identity before signing the parent and notarizing.

Before distributing 1.0.1 (build 101), test on macOS 14 and current macOS with disposable applications:

1. Fresh launch: decline plugin installation; reopen the app and confirm the offer does not repeat. Install from Settings, approve the login item if macOS requests it, and verify its running state.
2. Keep the user session logged in, quit WonderBox, move a disposable app from Applications to the Trash, verify that the filesystem event opens the review without a fixed 30-second wait; when Trash evidence is unavailable, allow the eight-second grace period, then verify that WonderBox opens a related-file review. Keep Files must not remove anything. Selected files must be recoverable from the Trash after confirmation.
3. Rename/move an app, perform an in-place update, restore it during the grace period, and keep a second installed copy. No uninstall prompt should appear for those cases. A running/restored/reinstalled app must not have its data cleaned. Repeat with a permanent fixture deletion and restricted access; incomplete coverage must be visible.
4. Uninstall the plugin from Settings and confirm it stops and stays unregistered after login. The containing helper stays bundled for later reinstallation, but no background service remains registered.
5. Visit Cleanup for the first time and decline automatic cleanup. Enable it later, check size-only/time-only/either settings, restart, and verify persistence. Exercise on disposable caches only; unknown/running/symlink/message data and Trash must remain untouched. Toggle off during a run and verify that no subsequent item begins.
6. Validate Fan and compact-window temperatures on Intel and Apple Silicon. Missing readings must remain unavailable, not zero or a fabricated per-core value. Check English/Chinese and light/dark layouts. Compare Quick Clean's estimate with its default-category scan and the post-clean result.

Automated tests cover tracker debouncing/moves/duplicates, queue persistence, scope filtering, scheduling boundaries, preferences, mutation locking, sensor validation, localization and offscreen layouts. They do not install a login item or approve system dialogs on the developer's account; the interactive acceptance above remains a release gate.

### 1.0.1 uninstall permission and latency checks

Verify Select All / Deselect All in both views, including while sizes are being filled in. Exercise an ordinary user-owned disposable Cookie file through the direct Trash stage and a denied Cookie fixture: Finder should not be invoked for the latter, other selected items should proceed, and Full Disk Access guidance must identify the current app copy. Do not assume administrator authentication grants TCC access or test by deleting real browser cookies. A permission-denied exact-name probe is not evidence of a file and must not appear as a removable item. Confirm that Restart Plugin preserves queued reviews and starts the updated embedded binary.

## Power monitoring acceptance (1.1.0)

The Power page reads no new privileged service. Apple Silicon energy counters use a dynamically resolved `libIOReport` subscription; missing symbols/channels degrade to SMC or unavailable readings. Only aggregate CPU/GPU energy channels are used, with explicit J/mJ/uJ/nJ conversion and actual monotonic sample intervals. SMC system power uses PSTR; adapter input/battery charging and unknown power rails are not substituted. Supported Intel fixed-point types are decoded explicitly; CPU-package fallbacks are labeled and never added to GPU/system power. No supported independent fan watt sensor is assumed: RPM is a separate measurement. Version 1.2.1 removes the unsupported fan-power card and fan RPM sampling from the power sampler. RPM remains in the Fan page and menu bar panel. A valid zero stays zero; opening the Fan page does not authorize a helper or apply a mode. The helper protocol remains v6.

History is an in-memory, bounded one-hour window, sampled only during the existing live-monitoring lifecycle. Gaps, invalid counters and changes of source break chart segments. Sandboxed builds return unavailable without opening IOReport or SMC. Private interfaces are not App Store APIs merely because they are dynamically loaded; remove/exclude the private implementations for a Store distribution.

Before release, compare system/CPU/GPU readings on Intel and Apple Silicon across macOS 14 and current macOS, test sleep/wake and repeated manual refreshes, and inspect English/Chinese layouts in light/dark mode. Check an unsupported/sandboxed host: missing watts must stay unavailable, not zero. Unit fixtures cover units, fixed-point formats, aliases/overlap, invalid readings, missing data, bounded history, source changes, coalescing/cancellation and chart layout; the read-only host smoke test does not prove cross-hardware coverage.

## Native battery charge limit

On supported Apple Silicon notebooks with macOS 26.4 or later, the Power page can read and adjust the system's charge limit. The Direct build loads PowerUI dynamically, checks capability and method signatures, uses only the limits offered by macOS, and reads back the new setting. Selecting 100% disables the fixed limit. There is no helper, private entitlement, SMC charging write, or periodic reapplication. The app skips this private interface at runtime in sandboxed builds; exclude the bridge from any Store distribution.

Before expanding release coverage, compare the app and System Settings values after setting and removing a limit from either interface, including after wake and app relaunch. An accepted setting is not a measurement of charging current: macOS decides when to apply the limit and can still charge to 100% for calibration.

## Menu-bar metrics acceptance (1.2.0)

The optional status-item sampler belongs to the App, not the main-window scene or popup. Both CPU and RAM displays default off and are independently persisted. Scene-level preference changes start/stop the sampler, including removal of the status item; hiding it preserves the saved choices. Sleep clears the current values, and wake establishes a fresh CPU baseline. This does not enable launch at login, install a helper or keep the existing disk/GPU/power/process monitors running in the background.

CPU uses aggregate host tick deltas; RAM reuses the existing App + Wired + Compressed calculation. Unavailable/invalid counters show a dash. Test all four display combinations, preference persistence, hidden/restored status items, color/template icons, main-window closing, sleep/wake and the existing click-to-open popup. Native MenuBarExtra fixture validation on macOS 26.5.2 covers live label updates, both icon styles and closed-window sampling; unit tests also exercise the production Mach reader. Intel/macOS 14 runtime coverage remains a separate compatibility check.

## Menu-bar system power (1.2.4)

`menuBarShowPower` is an independent opt-in preference, defaulting to false just like CPU/RAM. The existing app-owned status-item timer reads only SMC PSTR through `wc_smc_read_system_power`, using the same decoder and validation as the Power page. It never substitutes CPU/GPU sums, adapter input or battery charge rate. No IOReport reader, power history, helper, fan write or administrator prompt is started by this setting. Sandboxed builds skip the sensor call and show unavailable.

Power-only mode samples immediately, then approximately every three seconds, even with the main window closed. CPU keeps its existing one-second baseline interval when also enabled. Hidden/disabled status items stop sampling; sleep clears all values, wake restarts, and cancelled generations cannot republish old readings. Missing/invalid power shows `PWR —`; a measured zero shows `PWR 0.0 W`.

Unit coverage includes all eight display combinations, watt rounding/bounds, zero versus unavailable, independent default-off persistence, power-only intervals, hidden/restored items, sleep/wake, cancelled results and settings rendering. Native read-only smoke coverage accepts an unavailable sensor rather than claiming hardware support. Before release, verify a supported Mac's menu label against the Power page's **System Power**, window-closed refresh, relaunch persistence, icon styles and English/Chinese layouts. Intel/macOS 14 and unsupported-sensor runtime checks remain separate acceptance work.

On 2026-11-05, the development build on an M4 Max / macOS 26.5.2 showed the new preference off before enabling it, retained it across relaunch, and displayed live watts in the status item. With the main window closed (zero windows), the label changed from `PWR 23.3 W` to `PWR 29.8 W` over four seconds; reopening the compact dashboard still worked. This is a local lifecycle check, not cross-hardware calibration. The full 347-test suite completed with zero failures and 10 environment/opt-in skips; seven packaging tests and the universal arm64/x86_64 build also passed.

## Overview system power (1.2.4)

The Overview grid now includes a system-power card using the existing `PowerMonitor`
snapshot and the same SMC PSTR reading as the Power page. The view observes the
monitor directly, preserves measured zero, expires stale samples after ten seconds,
and shows `—` for missing readings. Its detail action opens the Power page. Overview
refresh requests both the ordinary metrics and power; it does not start an additional
sampler or add watts to the generic percentage sparkline.

Regression coverage includes system-versus-component readings, zero/missing/stale
samples, pause invalidation, compact/large layouts in both appearances and the shared
refresh action. The 2026-11-07 native screenshot pass used the installed app on an M4
Max / macOS 26.5.2 in both languages; other hardware and macOS versions remain outside
that runtime validation scope. No new sensor transport or privileged operation is added.

## CPU power compatibility and startup (1.2.2)

The Energy Model reader now retains CPU aggregate, per-die and known core-type energy names instead of dropping everything except `CPU Energy`. Classification prefers a valid whole-CPU aggregate, then a complete contiguous multi-die total family, then complete core-type families. Canonical/plural aliases are selected, never added together. An incomplete, invalid or ambiguous family is not published as whole-CPU watts; existing SMC fallbacks remain available. Native output capacity is 64 counters; an overflowing sample is rejected instead of returning a partial total. Unknown names and raw per-core/rail counters do not become CPU totals.

The serial power sampler obtains a measured delta after a cancellable 600 ms baseline interval on its first sample and after a reset/gap. Reset invalidates any in-flight priming operation. The UI shows measuring status during the initial refresh. No administrator access or `powermetrics` subprocess is introduced.

Regression fixtures cover core-type aliases, overlapping totals/types, complete and incomplete die families, invalid units, resets and duplicate counters. The native transport fixture verifies retained names and overflow behavior, and the host smoke check verifies CPU power on the first primed sample. The reporting machine's model/macOS was not provided, so this release fixes confirmed classification/startup gaps without claiming reporter-device or every-chip validation.

## M6 / macOS 27.2 CPU energy (1.2.3)

Legacy Energy Model CPU counters can freeze on macOS 27 without Apple's entitlement. The reader now appends a separately identified CLPC CPU aggregate for the exact pairing `com.apple.driver.AppleT8152CLPC` / `kern.osversion=26B123`. Runtime uses the live registry DriverID and report `0x00000010485d4bfc`; no firmware addresses are sampler inputs. Unknown drivers/builds have no CLPC mapping. On macOS 27 the classifier does not trust legacy CPU energy as a fallback; valid SMC CPU sensors remain eligible. A valid CLPC zero is retained, negative/reset/duplicate/invalid-unit samples stay unavailable, and legacy GPU readings remain separate.

The mapping was independently identified from Apple's macOS 27.2 (26B123) restore image, specifically the manifest's ApChipID 0x8152 kernel cache. [Firmware evidence](firmware/m6-27.2-clpc.json) records the source URL, hashes, driver UUID, CPU report and dependency trace. The static recognizer and descriptor format follow [macmon](https://github.com/vladkens/macmon/blob/main/docs/clpc-discovery.md); its MIT notice is included in the app's resources. No administrator prompt, private entitlement, helper change or powermetrics subprocess is added.

This establishes report identity, not measurement accuracy or access on a remote Mac. Native IOReport getters verify the descriptor's group, nJ unit, driver and full ID. Fixtures verify source precedence, invalid counters and build gating; the existing host smoke tests preserve macOS 26 behavior. An M6 runtime test on macOS 27.2 remains outstanding and must not be described as already completed. Check idle and CPU load, sleep/wake, stable unit conversion and GPU/system independence on that device.
