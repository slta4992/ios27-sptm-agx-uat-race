
## 2026-12-30 — round56: Sal4992 panel (13 items)
New module `Cyanide/Sal4992/` (auto-included by the synchronized group):
- `SalZip.{h,m}` — ZIP writer/reader on zlib (store + deflate, streaming copy).
- `SalMachO.{h,m}` — thin arm64 LC_LOAD_DYLIB injection into header padding; reports `no room` instead of shifting bytes.
- `SalTools.{h,m}` — backend: crash-loop guard, LaunchServices rebuild + icon-cache clear, profile report/import/export,
  attempt-counter reset + single-run lock, deb inspect/install (payload only, maintainer scripts saved not run),
  IPA repack/inject, container backup/restore, entitlements plist writer.
- `SalToolsViewController.{h,m}` — trilingual (en/ar/zh) table panel; opened from the toolbox as `sal4992`.
Wiring: `PenumbraToolboxBridge` identifier, `PenumbraToolbox.swift` case, `AppDelegate` crash-guard registration,
`SceneDelegate` auto-activate gate.
Deliberately refused (documented in-app, not fake): in-app IPA install without signing (TXM/trust cache),
session-memory tweak injection and runtime entitlement patching (no verified cs_blob / p_csflags offsets for 27.2.1).
Item 10 changed: user asked to leave every name/signature/dylib carrying his handle untouched, so no renames.
Arabic pack: 1394 → 1464 entries (tool descriptions, alerts, cache cleaner, thermal, dock, switcher).
Not device-tested (no iOS hardware here).

## 2026-12-30 — round57: identifiers/credits restored to original owners
- Bundle id back to `com.sociart.penumbra` (+ `.controls`); URL scheme + keychain/queue domains restored.
- `kexploit_sal4992.{h,m}` → `kexploit_opa334.{h,m}`; all symbols back to `kexploit_opa334*`.
- `Cyanide/Sal4992/` → `Cyanide/PenumbraTools/`; classes `PenumbraTools`, `PenumbraZip`,
  `PenumbraMachO`, `PenumbraToolsViewController`; C entry `penumbra_tools_make_view_controller`;
  UserDefaults keys `PenumbraTools*`; work dir `Documents/PenumbraTools`; toolbox id `tools`.
- Arabic pack + source json author strings → `@_kolbicz`, `@MinePlayer16`, `rooootdev`, `kolbicz`.
- About → Twitter link back to `twitter.com/_kolbicz`.
- Credit only: `sal4992` (Telegram) added to README.upstream.md credits, README.md, About row.

## 2026-12-30 — round58: 100% arabic pass + CI localization gate
- PenumbraL10n now routes through `CyanideLocalized` (pack) for Arabic and follows
  Settings → Language; `isRTL` drives `.environment(\.layoutDirection, …)` on the
  panel and toolbox roots.
- Console: `PenumbraModel.append` translates every line through the active pack, so
  engine status lines are no longer mixed-language. The manager's status/console
  literals were moved from Chinese source to English source; the zh pack got the
  matching entries + patterns so Chinese output is unchanged.
- Arabic pack: 1464 → 1601 entries (+ patterns for `Device: …`, `matched …`,
  `kernel_base: …`, …). Covered: activation screen (IDLE/ACTIVE/WORKING, Activate /
  Deactivate / Inject, Auto-activate, CONSOLE), toolbox rows, settings + installer
  copy, docs, alerts, and every built-in package name/short + long description +
  warning, plus the 6 items of the default remote bundle feed.
- New `ci/localization_guard.py`: scans UIKit text setters, alert titles/messages,
  action titles, placeholders, `CyanideLocalized`/`PenumbraL10n.t` call sites,
  SwiftUI `Text`, bundle metadata dict keys/args, and the remote feed. Prints
  `path:line: [kind] untranslated: "…"` and exits 1, so the build stops before
  packaging. `ci/verify_ipa.py` re-checks the shipped bundle afterwards.
- Both workflows run the guard before `./build.sh` and the verifier after it.
- Scope that stays English on purpose: developer/diagnostic trace lines (NSLog /
  KRW API dumps), field keys and technical values (BUILD, KERNEL_BASE, 24B156,
  iPhone15,4, matched), paths and person/account/repo names.

## 2026-12-30 — round59: engine lied about readiness (KASLR base = 0)
- Symptom from the user's chain log: `[OK] Kernel access is ready` at 12:08:10.428,
  then ~40 reads against 0x0…0x78, `kernel proc not found`, `SpringBoard proc=0`,
  RemoteCall never opened.
- Cause: on iOS 27 `kexploit_krw_ready()` → `terminus_backend_active()` →
  `gTerminusActive && krw_is_ready()`. `krw_is_ready()` only means "the context was
  initialised once"; `g_kernel_base` had been zeroed by
  `persist_clear_recovered_kernel_state()` (parked-session teardown), so every
  caller read a bare offset while the UI still said ready.
- Fix in `terminus_bridge.m`: readiness = canonical base AND a real `krw_kreadbuf`
  probe at that base (2 s cache) + one honest log line instead of silence; `run()`
  rebuilds a context that cannot read; `kread/kwrite` refuse non-canonical
  addresses (no more silent zero fill). `persist_clear_recovered_kernel_state()`
  asks the iOS 27 backend to re-publish instead of zeroing the shared globals.
- Verified at source level only (no iOS hardware here); the build must be run.
