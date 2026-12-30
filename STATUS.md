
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
