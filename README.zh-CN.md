# Penumbra

[English](README.md) | 简体中文

Penumbra 是一个面向 **iOS 27.0 – 27.2.1** 的**半越狱**工具，由 [SemiJB27](https://github.com/mingzi88066/SemiJB27) 改造而来：把
[Terminus](https://github.com/Revealer-team/Terminus)（基于 ANE 的内核读写）和
Cyanide 的用户空间 tweak 注入结合起来，并重做了一套一键式的界面。

- **点一下**：匹配精确的机型/build profile → 解 KASLR → 拉起 ANE 内核原语 → 校验内核读写。
- **激活之后**：内核读写、用户空间注入（SpringBoard / App tweak）以及内置工具集可用。
- **半越狱**：不绕 SPTM/PPL、无 bootstrap、不持久化；重启即失效，需要重新点一次。

## 支持的机型

支持范围绑定到精确的机型和系统 build。本版本内置 **17 条 profile**，均带内核读写能力、并经真机验证：

| 机型 | build | 系统 |
| --- | --- | --- |
| iPhone 11（`iPhone12,1`） | `24B156` / `24B119` | 27.2.1 / 27.2 |
| iPhone 11 Pro（`iPhone12,3`） | `24B156` | 27.2.1 |
| iPhone SE 2（`iPhone12,8`） | `24A446` / `24B156` | 27.0.1 / 27.2.1 |
| iPad mini A17 Pro（`iPad16,1`） | `24B156` | 27.2.1 |
| iPhone 14 Pro Max（`iPhone15,3`） | `24B156` / `24B5089g` | 27.2.1 / 27.2 beta 2 |
| iPhone 15 Pro（`iPhone16,1`） | `24B156` | 27.2.1 |
| iPhone 15 Pro Max（`iPhone16,2`） | `24A446` | 27.0.1 |
| iPhone 16e（`iPhone17,5`） | `24A446` | 27.0.1 |
| iPhone 17 Pro（`iPhone18,1`） | `24A446` | 27.0.1 |
| iPhone 17 Pro Max（`iPhone18,2`） | `24B156` | 27.2.1 |
| iPhone 18 Pro（`iPhone19,2`） | `24A446` | 27.0.1 |
| iPhone Duo（`iPhone19,4`） | `24A94425` / `24A94232` / `24B91034` | 27.1 / 27.1 / 27.2.1 |

未知的机型/build 组合会在 ANE 初始化前直接失败（fail closed）。
iOS 27.3 及以上不支持（ANE 解析器漏洞已在那里修复）。

## 构建

GitHub Actions 工作流 **Build Penumbra IPA**（`macos-26-intel`）产出未签名 IPA。本地构建：

```sh
SDK=iphoneos ARCHS=arm64e ./build.sh
```

产物：`build/Penumbra-<version>.ipa`（arm64e，未签名，需自行签名）。

Bundle ID：`com.sociart.penumbra`（扩展：`com.sociart.penumbra.controls`）。

## 目录

- `Cyanide/` — App 与工具集（界面：`Cyanide/SemiJB/PenumbraHome.swift`）
- `Cyanide/terminus/` — 内嵌的 Terminus：源码、模板、device profiles
- `Cyanide/kexploit/` — 内核利用胶水层与 Terminus 桥接

## 致谢与许可

Penumbra 基于 **[SemiJB27](https://github.com/mingzi88066/SemiJB27)**（内嵌 Terminus 与 Cyanide 的 iOS 27 半越狱项目）改造而来，其上游为：

- [Terminus](https://github.com/Revealer-team/Terminus) — GPL-3.0（含 Dopamine 例外）
- Cyanide — AGPL-3.0

Penumbra 沿用相同的许可。
