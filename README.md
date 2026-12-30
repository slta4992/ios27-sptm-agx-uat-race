# Penumbra

English | [简体中文](README.zh-CN.md)

Penumbra is a **semi-jailbreak** for iOS 27.0 – 27.2.1, derived from
[SemiJB27](https://github.com/mingzi88066/SemiJB27). It combines
[Terminus](https://github.com/Revealer-team/Terminus) (ANE-based kernel
read/write) with Cyanide's userland tweak injection, behind a rebuilt one-tap
UI.

- **One tap**: matches the exact device/build profile, resolves KASLR, brings
  up the ANE kernel primitive and verifies kernel R/W.
- **After activation**: kernel read/write, userland injection (SpringBoard /
  app tweaks) and the bundled tool set become available.
- **Semi-jailbreak**: no SPTM/PPL bypass, no bootstrap, no persistence. A
  reboot ends the session; tap again to re-activate.

## Supported devices

Support is tied to an exact device and OS build. This build ships **17
profiles**, all with kernel read/write capability and on-device validation:

| Device | Build | iOS |
| --- | --- | --- |
| iPhone 11 (`iPhone12,1`) | `24B156` / `24B119` | 27.2.1 / 27.2 |
| iPhone 11 Pro (`iPhone12,3`) | `24B156` | 27.2.1 |
| iPhone SE 2 (`iPhone12,8`) | `24A446` / `24B156` | 27.0.1 / 27.2.1 |
| iPad mini A17 Pro (`iPad16,1`) | `24B156` | 27.2.1 |
| iPhone 14 Pro Max (`iPhone15,3`) | `24B156` / `24B5089g` | 27.2.1 / 27.2 beta 2 |
| iPhone 15 Pro (`iPhone16,1`) | `24B156` | 27.2.1 |
| iPhone 15 Pro Max (`iPhone16,2`) | `24A446` | 27.0.1 |
| iPhone 16e (`iPhone17,5`) | `24A446` | 27.0.1 |
| iPhone 17 Pro (`iPhone18,1`) | `24A446` | 27.0.1 |
| iPhone 17 Pro Max (`iPhone18,2`) | `24B156` | 27.2.1 |
| iPhone 18 Pro (`iPhone19,2`) | `24A446` | 27.0.1 |
| iPhone Duo (`iPhone19,4`) | `24A94425` / `24A94232` / `24B91034` | 27.1 / 27.1 / 27.2.1 |

Unknown device/build pairs fail closed before the ANE initialisation.
iOS 27.3 and later are not supported (the ANE parser bug is fixed there).

## Build

GitHub Actions workflow **Build Penumbra IPA** (`macos-26-intel`) produces an
unsigned IPA. Local build:

```sh
SDK=iphoneos ARCHS=arm64e ./build.sh
```

Output: `build/Penumbra-<version>.ipa` (arm64e, unsigned — sign it yourself).

Bundle identifier: `com.sociart.penumbra` (extension:
`com.sociart.penumbra.controls`).

## Layout

- `Cyanide/` — the app and tool set (UI: `Cyanide/SemiJB/PenumbraHome.swift`)
- `Cyanide/terminus/` — embedded Terminus: sources, templates, device profiles
- `Cyanide/kexploit/` — kernel exploit glue and the Terminus bridge

## Credits and licence

Penumbra is built on **[SemiJB27](https://github.com/mingzi88066/SemiJB27)**
(the iOS 27 semi-jailbreak project that embeds Terminus and Cyanide), which in
turn builds on:

- [Terminus](https://github.com/Revealer-team/Terminus) — GPL-3.0 (with the
  Dopamine exception)
- Cyanide — AGPL-3.0

Contributors are listed in [README.upstream.md](README.upstream.md#credits) —
including `sal4992` ([Telegram](https://t.me/sal4992)) for the iPhone15,4 /
iOS 27.2.1 (24B156) device profile, the A16 build pipeline and the Tools panel
(project `slta`).

Penumbra follows the same licences.
