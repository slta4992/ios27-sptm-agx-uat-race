# iOS 27.0.1 (A17 Pro / iPhone16,2 / 24A446) — SPTM UAT ↔ AGX RTK Cross-Domain Race

**Status:** static analysis only. No on-device proof of concept, no reliable primitive yet.
**Scope:** understand whether SPTM UAT (`sptm_uat_remove_ctx_id`) and AGX RTK firmware MMU UAT code can race on shared translation state on A17 Pro, and document the mitigation Apple shipped in iOS 27.2.
**Result so far:** the 27.2 diff shows Apple added Dekker locks inside SPTM for exactly the UAT paths this research targeted — strong evidence the interleaving is a real concern, but *no* evidence yet that it is exploitable on 27.0.1.
**Not affiliated with Apple.** See [§10](#10-legal--responsible-disclosure).

---

## Document conventions

| Symbol | Meaning |
|---|---|
| ✅ | Re-derived from the binary during analysis; reproducible with the scripts in this repo |
| ⚠️ | Read from disassembly but not independently re-checked |
| ❓ | Recorded value that is internally inconsistent or unconfirmed — **do not trust without re-deriving** |

All offsets are **file offsets into the raw (decompressed) payload** unless prefixed with `0xffff`, in which case they are virtual addresses in the stated disassembly address space. A `sub_XXXXXXXX` name is the IDA/Ghidra auto-name for the function at that VA.

`H` is the SPTM UAT state object, reached through the global pointer at `0xfffffff0270921B8`:

```c
uint64_t H = *(uint64_t *)0xfffffff0270921B8;
```

---

## 1. Summary

On iOS 27.0.1 (`24A446`):

1. SPTM's `sptm_uat_remove_ctx_id` (`sub_fffffff0270ac974`) mutates UAT slots, issues `tlbi`, and writes `context_id = 0xFFFF`, but only takes its internal `ttbat_lock` (`H + 0x60`). It does **not** participate in the AGX Dekker protocol.
2. AGX RTK firmware (`armfw_g16p.im4p`) already serialises its own UAT idle/wake/flush paths with a **Dekker lock** (`_dekkerlock_lock` / `_dekkerlock_unlock`) at `state_object + 0x10`, using peer ID `w1 = 1`.
3. Because the two domains use different (non-overlapping) mutual exclusion, writes to shared UAT state (`slot`, `context_id`, `enabled` flags) are not mutually excluded by construction. This is a *design observation*, not a demonstrated bug.
4. iOS 27.2 (`24B119`) adds the missing half: `uat_dekkerlock_lock`, `uat_dekker_gate_lock` and `uat_sync_outer_tlb_sapt_flush` appear inside six SPTM UAT functions, together with the DeviceTree property `verify-gmmu-tlbis-at-sync`. That is the mitigation (or the fix for a bug Apple chose not to document).
5. Secondary vector, unexplored: GPU-initiated PTE modification. AGX has no DART/IOMMU in this path but does have microPPL, which would have to be bypassed first.

**Important:** a panic caused by racing is *not* a bypass — it is SPTM's assertions working. The only useful outcome is a clean primitive (controllable slot / PTE state) without a panic.

**The whole finding in one flow** (details and confidence markers in §4):

```text
  Metal / IOKit client
        │  create or destroy a GPU queue or context · kill a GPU task
        ▼
  EL1 · kernel
        ├── AGXGartG16 · sub_fffffff0083B6A4C
        │        mode flag @ 0xfffffff00B3F5DE8, bit 0
        │        ├── 1 ──▶ IOUAT ── ioctl 0xBEE1 ──▶ GL2 SPTM
        │        └── 0 ──▶ AGX-internal ──▶ AGX/RTK domain
        │
        └── AGXFirmwareKextRTBuddy::powerStateChange 0xfffffff0083132BC
                 │  RTBuddy message (async, independent of the CPU in GL2)
                 ▼
  GL2 · SPTM firmware                        RTK · AGX firmware
  sptm_uat_remove_ctx_id                     __rtk_mmu_uat_idle / wake
    lock : ttbat_lock  @ H+0x60                lock : Dekker @ state+0x10, peer 1
    work : slot · tlbi · context_id=0xFFFF     work : state+0x638, +0x11, +0x14
        │                                          │
        └───────────────────┬──────────────────────┘
                            ▼
                  shared UAT state (§4.2)
                            │
                 post-condition check (§4.11)
                    ├── holds ──▶ ioctl returns, translation updated  ← goal
                    └── breaks ─▶ VIOLATION_UAT ──▶ panic           ← not a bug
```

The two lock columns never touch each other: that is the entire hypothesis, and Apple's 27.2 change is the missing edge (§4.7, §4.12).


---

## 2. Target environment

| Component | Value |
|---|---|
| Device | iPhone 15 Pro Max (`iPhone16,2`, board `D84AP`) |
| SoC | A17 Pro (T8130) |
| SPTM firmware | `sptm.t8122.release.im4p` — **naming quirk:** A17 Pro/T8130 uses the `t8122` SPTM build |
| Target iOS | 27.0.1 (`24A446`) |
| Patched iOS (for diff) | 27.2 (`24B119`; beta 3 = `24B5099f`) |
| Outer kernelcache Mach-O UUID | `4060C064-49CF-CA7A-653B-8AE3B2524400` |
| Kernel image (static) base | `0xfffffff000000000` |
| Kernel outer Mach-O base | `0xfffffff007004000` |
| `com.apple.kernel` fileset base | `0xfffffff00700C000` |
| SPTM disassembly VA base | `0xfffffff027000000` |
| AGX firmware disassembly VA base | `0xfffffc0000000000` |

**Three different "bases" are in play.** Address arithmetic in this document is always stated against one of them explicitly; when converting by hand, check which one applies. Example: the AGX mode flag byte is `0xfffffff00B3F5DE8`, i.e. `+0xB3F5DE8` from the static image base `0xfffffff000000000`, but `+0x43F1DE8` from the outer Mach-O base `0xfffffff007004000`.

---

## 3. Static analysis findings

### 3.1. SPTM, 27.0.1 vs 27.2

| | 27.0.1 | 27.2 |
|---|---|---|
| Payload size | 1,212,448 bytes | 1,212,448 bytes |
| Function count | 567 | 570 (+3) |
| `VIOLATION_UAT` strings | 36 | 36 |

Identical payload size with three extra functions means the added code fits in existing padding/alignment slack — worth keeping in mind when diffing, because byte-level diffing will be noisy.

**Patchfinder offsets (raw SPTM payload, file offsets):**

| Symbol / target | 27.0.1 | 27.2 | Delta |
|---|---|---|---|
| `sptm_determine_kernel_ctrr` | `0xAEEB4` | `0xAF818` | +0x964 |
| `sptm_init` | `0xAE468` | `0xAEDCC` | +0x964 |
| `cpu_lock_system_registers` | `0xB0654` | `0xB10E4` | +0xA90 |
| `ctrr_lock_boot` | `0xB2074` | `0xB2B04` | +0xA90 |
| `bootstrap_unmap` | `0xBBB20` | `0xBC6E4` | +0xBC4 |

**`MSR CTRR_*_EL2` sites:** 14 instructions in both builds. In 27.0.1 they cluster around `0xB08D8`, `0xB1E90`, `0xB21F8` — plus one isolated site at `0xD7F18` that sits far outside the other three and is probably an unrelated function ❓.

**Strings added in 27.2:** `uat_sync_outer_tlb_sapt_flush`, `uat_dekkerlock_lock`, `uat_dekker_gate_lock`.

**UAT functions that gained Dekker locking in 27.2 (SPTM VAs):**

| Function | Role |
|---|---|
| `sub_fffffff0270AC974` | `sptm_uat_remove_ctx_id` (ep11) |
| `sub_fffffff0270AD4B8` | — |
| `sub_fffffff0270AE5F0` | `sptm_uat_prepare_fw_unmap_continue` (ep7) |
| `sub_fffffff0270AF730` | `uat_state_get_root_table_paddr` (ep9) |
| `sub_fffffff0270B1BC4` | gate lock only |
| `sub_fffffff0270EB104` | lock only |

**SPTM UAT state object `H`:**

| Offset in `H` | 27.0.1 | 27.2 | Meaning | Confidence |
|---|---|---|---|---|
| `+0x60` | `ttbat_lock` (CAS) | `ttbat_lock` | SPTM-internal lock | ✅ |
| `+0x78` / `+0x148` | slot array pointer | slot array pointer | 16 bytes per slot | ❓ |
| `+0x80` | enabled flag | enabled flag | — | ⚠️ |
| `+0x82` / `+0x92` | 16-bit counter array | 16-bit counter array | — | ⚠️ |
| `+0x138` / `+0x148` | pointer to struct holding `context_id` | pointer (shifted +0x10) | `context_id` at `struct + 0x18` | ⚠️ |
| `+0x1A0` / `+0x1B0` | verify flag | verify flag (shifted +0x10) | — | ⚠️ |
| `+0x638` / `+0x648` | (in 27.0.1 this offset falls inside the `sctlr_el1` context struct) | gate flag | — | ❓ |

❓ **Two open inconsistencies in this table:**

- The slot-array row is recorded as `+0x78` → `+0x148`. Every other 27.0.1→27.2 row shifts by exactly `+0x10`, so the 27.2 value should be `+0x88`. Either `0x78` or `0x148` is a transcription error; re-derive before trusting.
- If the whole struct shifted by `+0x10`, the 27.2 gate flag at `+0x648` implies a 27.0.1 offset of `+0x638` — which is exactly the offset the AGX RTK side writes (`state + 0x638`). It is unclear whether this is the same shared word or a coincidence of layout. This is the single most important thing to confirm, because it decides whether the race touches genuinely shared memory.

**Dekker timeout constant (27.2):** `mov w9, #0xd40; movk w9, #0x3, lsl #0x10` → `0x3D40` = 15,680 ticks.

### 3.2. AGX RTK firmware (`armfw_g16p.im4p`)

The `rkosftab` container holds three arm64e preload Mach-O blobs. Recorded spans:

| Blob | Span | Size |
|---|---|---|
| Blob 1 (`agx_blob1_full.bin`) | `0x60` .. `0x129DF0` | 0x129D90 |
| Blob 2 (`agx_blob2_macho.bin`) | `0x129DF0` .. `0x253B80` | 0x129D90 |
| Blob 3 | `0x253B80` .. EOF | — |

❓ Both blobs come out to exactly the same size (`0x129D90`). That is suspicious enough to re-check the split points: either the container really is two equal-sized payloads, or the boundary for blob 1 was measured from the wrong start (e.g. the `0x60` header offset applied to the wrong end).

**Functions in `__TEXT.__gxf_code` (VA `0xfffffc000005C000`):**

| Symbol | VA |
|---|---|
| `__rtk_mmu_uat_flush_request` | `0xfffffc000005C65C` |
| `__rtk_mmu_uat_idle` | `0xfffffc000005C7A4` |
| `__rtk_mmu_uat_wake` | `0xfffffc000005C86C` |
| `__rtk_mmu_tlb_invalidate_all` | `0xfffffc0000060528` |
| `_dekkerlock_lock` | `0xfffffc000005C8B0` |
| `_dekkerlock_unlock` | `0xfffffc000005C8F8` |

**Dekker lock layout:**

- `state_object` is loaded from `[__DATA.__gxf_data + 0x1F0]`, i.e. the slot at `0xfffffc000006C1F0` (`__gxf_data` base therefore lands at `0xfffffc000006C000`).
- Lock structure at `state_object + 0x10`:

| Offset | Size | Field |
|---|---|---|
| `+0x0` | 1 | peer 0 flag byte |
| `+0x1` | 1 | peer 1 flag byte (RTK uses `w1 = 1`) |
| `+0x2` | 2 | padding (implied by 32-bit alignment of the next field) |
| `+0x4` | 4 | `turn` |

- `__rtk_mmu_uat_idle` / `wake` / `flush_request` all go through a thin wrapper at `0xfffffc000005C7F4`:

```asm
add x0, x0, #0x10     ; x0 = &lock
mov w1, #1            ; peer id = 1
b   _dekkerlock_lock
```

- Other RTK-mutated state: `state + 0x638` (idle/wake flag), `+0x11`, `+0x14`.

**Patchbay symbols:**

- `__rtk_patch_uat_gptbat_base` (`0x65109` in blob 1, `0x65149` in blobs 2–3)
- `__rtk_patch_uat_gptbat_size`
- `__rtk_patch_uat_ppl_shared_base`
- `__rtk_patch_uat_ppl_shared_l2_phys`

### 3.3. Userland → SPTM call chain (kernelcache)

**A. IOUAT, `com.apple.kernel`**

| Item | Address |
|---|---|
| `taskDied` | `sub_fffffff00AFAA538` |
| ↳ `commitUnmaps` | `sub_fffffff00AFAA700` |
| `removeClientContextID` | `sub_fffffff00AFAB72C` |
| `setClientContextID` | `sub_fffffff00AFAB5EC` |

`removeClientContextID` invokes the vtable slot `[x19, #0x20] + 0x48` with `w1 = 0xBEE1` (`UAT_PPL_IOCTL_REMOVE_CONTEXT_ID`); `setClientContextID` uses `UAT_PPL_IOCTL_SET_CONTEXT_ID`.

**B. `AGXGartG16`, `com.apple.AGXG16P`**

- Class initialized at `0xfffffff00838E180`, instance size `0x2F8`, primary vtable `0xfffffff007DC1000`:

| Vtable slot | Target | Role |
|---|---|---|
| `+0x80` | `sub_fffffff0083B6A4C` | set / remove Context ID |
| `+0x88` | `sub_fffffff0083B692C` | unmap / `commitUnmaps` |

- Inside `sub_fffffff0083B6A4C`:
  - current Context ID: `[x19, #0x1E8]`
  - UAT/PPL struct pointer: `[x19, #0x2C8]` (`+0x10` for the IOUAT path, `+0x18` for the internal AGX path)
  - global mode flag byte at `0xfffffff00B3F5DE8`:
    - bit 0 set → `removeClientContextID` / `setClientContextID` (`0xAFAB72C` / `0xAFAB5EC`) — the SPTM-mediated path
    - bit 0 clear → `0xfffffff0083C9C40` / `0xfffffff0083C9E20` — the AGX-internal path

**C. `IOGPUDeviceUserClient`, `com.apple.iokit.IOGPUFamily`**

Candidate external methods for queue/context teardown:

- `s_new_command_queue`
- `s_delete_command_queue`
- `s_create_io_command_queue`
- `s_destroy_io_command_queue`
- `s_create_io_command_buffer` / `s_destroy_io_command_buffer`
- `IOGPU::terminateQueues()` (`0xfffffff009D64E5C`)

SPTM telemetry counters observed via `AGXG16P` (useful as race detectors):

- `kern.sptm.event_counters.UAT_UNMAP_PROCESSED`
- `kern.sptm.event_counters.UAT_UNMAP_MARKED`
- `kern.sptm.event_counters.UAT_UNMAP_UNMARKED`

**D. AGX RTBuddy side, `com.apple.AGXFirmwareKextG16PRTBuddy`**

| Item | Address / value |
|---|---|
| `AGXFirmwareKextRTBuddy::powerStateChange` | `0xfffffff0083132BC` |
| `AGXFirmwareKextRTBuddy::powerStateChangeGated` | `0xfffffff0083136CC` |
| DT properties | `gpu-idle-off-delay-ms`, `gpu-fender-idle-off-delay-ms`, `gpu-fw-early-wake-timeout-ms` |

The `AGXFender` base-class methods `didGPUWakeUp`, `resetGPCSleepStateBits`, `readTimerSleepControl`, `writeTimerSleepControl` are `"Unimplemented"` stubs in `AGXG16P`; the concrete implementations live in subclass vtables at `0xFFFFF007DC2020`, `0xFFFFF007DC2F30`, `0xFFFFF007DC3D80`, `0xFFFFF007DC4C90` ⚠️ (recorded as bare `0x7DCxxxx` in the original notes and expanded here by assumption — verify the high bits).

---

## 4. How SPTM works in this path

SPTM (Secure Page Table Monitor) is GL2 firmware: it runs above EL2, owns the translation tables that EL0/EL1 depend on, and is entered from the kernel through synchronous calls — not as a schedulable thread. Two consequences drive everything below:

1. The kernel orders its own accesses with its own locks, but it holds no object that orders a synchronous SPTM call against an asynchronous RTK firmware wake-up.
2. SPTM's internal `ttbat_lock` (`H+0x60`) is private to SPTM. It is **not** the lock the AGX firmware takes, so it cannot exclude the RTK domain — not by policy, but by construction.

**Diagram legend:** solid edges ✅ were read from disassembly; dashed edges ⚠️/❓ are inferred and need confirmation. All diagrams are reconstructions from the 27.0.1 static analysis described in §3, not from a running debugger.

**Diagram index:**

| Diagram | Question it answers |
|---|---|
| §4.1 | Who talks to whom — which level owns which table |
| §4.2 | Do `H` and `state_object` overlap at all? |
| §4.3 | What `sptm_uat_remove_ctx_id` does, step by step |
| §4.4 | What the RTK Dekker lock actually protects |
| §4.5 | Where the two domains overlap in time |
| §4.6 | Which userland action even reaches SPTM |
| §4.7 | What 27.2 adds |
| §4.8 | **How the kernel enters SPTM** (call + endpoint dispatch) |
| §4.9 | **SPTM boot order** and where the 27.2 deltas land |
| §4.10 | **Context-ID / slot lifecycle** — the state a race would corrupt |
| §4.11 | **The failure path** — when `VIOLATION_UAT` fires and what it costs you |
| §4.12 | **27.2 lock timeline** — how the fixed path serialises |

### 4.1. Layers and trust domains

```mermaid
flowchart TB
    subgraph EL0["EL0 · client"]
        APP["Metal / IOKit client<br/>create or destroy GPU queue · kill GPU task"]
    end

    subgraph EL1["EL1 · kernel and kexts"]
        IOG["IOGPUDeviceUserClient<br/>com.apple.iokit.IOGPUFamily"]
        GART["AGXGartG16<br/>com.apple.AGXG16P · init 0xfffffff00838E180<br/>vtable+0x80 → sub_fffffff0083B6A4C"]
        IOU["IOUAT<br/>removeClientContextID 0xAFAB72C<br/>setClientContextID 0xAFAB5EC"]
        RTB["AGXFirmwareKextG16PRTBuddy<br/>powerStateChange 0xfffffff0083132BC"]
    end

    subgraph GL2["GL2 · SPTM firmware"]
        RM["sptm_uat_remove_ctx_id<br/>sub_fffffff0270AC974"]
        TTB["ttbat_lock<br/>H+0x60 · CAS"]
        HST["UAT state object H<br/>ptr @ 0xfffffff0270921B8"]
    end

    subgraph RTKF["RTK · AGX firmware · armfw_g16p.im4p"]
        IDLE["__rtk_mmu_uat_idle / wake / flush_request<br/>__gxf_code 0x5C65C .. 0x5C86C"]
        DEK["Dekker lock<br/>state_object+0x10 · peer 1"]
        MPPL["microPPL<br/>secondary vector"]
    end

    SH[("shared UAT slots<br/>16 bytes per slot · context_id · enabled flags")]

    APP --> IOG --> GART
    GART -- "mode flag bit0 = 1" --> IOU
    IOU -- "ioctl 0xBEE1" --> RM
    RM --> TTB
    RM --> HST
    RTB -- "RTBuddy message" --> IDLE
    IDLE --> DEK
    HST ==> SH
    DEK -. "state+0x638 / +0x11 / +0x14 ⚠️" .-> SH
    GART -. "GPU-initiated PTE writes ❓" .-> MPPL
    MPPL -. "writes the same tables ❓" .-> SH
```

Read it as: the only path that puts SPTM in the picture is the IOUAT ioctl. The RTK side never calls SPTM; it takes its own lock and writes its own offsets. The two meet only at the shared table.

### 4.2. The two state objects, side by side

```c
uint64_t H            = *(uint64_t *)0xfffffff0270921B8;  // SPTM global, GL2
uint64_t state_object = *(uint64_t *)0xfffffc000006C1F0;  // __gxf_data + 0x1F0, RTK
```

Unified view of the two tables in §3.1 and §3.2 — this is the map that decides whether the race touches genuinely shared memory:

| Object | Offset | Field | Conf. |
|---|---|---|---|
| `H` (SPTM) | `+0x60` | `ttbat_lock` (CAS) — the only lock SPTM takes in this path | ✅ |
| `H` | `+0x78` | slot array pointer, 16 bytes per slot | ❓ |
| `H` | `+0x80` | enabled flags, per slot | ⚠️ |
| `H` | `+0x82` | 16-bit counter array | ⚠️ |
| `H` | `+0x138` | pointer to context struct; `context_id` at `+0x18` | ⚠️ |
| `H` | `+0x1A0` | verify flag | ⚠️ |
| `H` | `+0x648` | 27.2 gate flag; in 27.0.1 this offset falls inside the ctx struct (`sctlr_el1`) | ❓ |
| `state_object` (RTK) | `+0x10` | Dekker lock: `flag0` (u8), `flag1` (u8), 2 B padding, `turn` (u32) | ✅ |
| `state_object` | `+0x11`, `+0x14` | written by RTK around idle/wake | ⚠️ |
| `state_object` | `+0x638` | idle / wake flag | ⚠️ |

Memory map view of the same two objects — this is the picture to keep in mind while reading §4.3 through §4.12:

```text
 H — SPTM UAT state (GL2)              [OK] = re-derived ✅   [W] = ⚠️   [Q] = open ❓
 ────────────────────────────────────────────────────────────────────────────────────
 H+0x60   [OK]  ttbat_lock (CAS) — the ONLY lock SPTM takes on this path
 H+0x78   [Q]   slot array pointer, 16 bytes per slot
 H+0x80   [W]   enabled flags, per slot
 H+0x82   [W]   16-bit counters — backs the three UAT_UNMAP_* telemetry events
 H+0x138  [W]   pointer to ctx struct; context_id sits at struct+0x18
 H+0x1A0  [W]   verify flag
 H+0x648  [Q]   27.2 gate flag   (0x638 in 27.0.1?)
```

```text
 state_object — RTK firmware
 ────────────────────────────────────────────────────────────────────────────────────
 state+0x10   [OK]  Dekker lock:  f0 (u8) | f1 (u8) | pad (2 B) | turn (u32)
 state+0x11   [W]   f1 — the peer 1 flag byte, written around idle / wake
 state+0x14   [W]   written around idle / wake
 state+0x18   [—]   unknown
 state+0x638  [W]   idle / wake flag
 ────────────────────────────────────────────────────────────────────────────────────
 everything above is written under the RTK Dekker lock (peer 1) only
```

```text
      H+0x60  ttbat_lock                       state+0x10  Dekker(peer 1)
          │                                        │
          │ guards                                 │ guards
          ▼                                        ▼
   slot · ctx · tlbi                        +0x638 · +0x11 · +0x14
          │                                        │
          └─────────── no lock is shared ──────────┘
                       neither side excludes the other
```

The `0x638` / `0x648` pair is the crux: if the 27.2 shift is uniformly `+0x10`, the 27.0.1 gate flag sat at `+0x638` — the exact offset RTK writes its idle/wake flag to. That alignment is the hypothesis, not a measured fact.

The single question that matters: **is `H+0x648` (the 27.2 gate flag) the same word as `state+0x638`?** If the 27.2 layout shift is uniformly `+0x10`, the 27.0.1 gate flag would have been at `+0x638` — exactly where RTK writes its idle/wake flag. Either two unrelated objects collide on that offset by coincidence, or it is one object being written by both domains under different locks. Nothing in the current analysis settles it (§7).

### 4.3. `sptm_uat_remove_ctx_id`: what SPTM actually does

```mermaid
flowchart TD
    A["ioctl UAT_PPL_IOCTL_REMOVE_CONTEXT_ID<br/>w1 = 0xBEE1"] --> B["sptm_uat_remove_ctx_id<br/>sub_fffffff0270AC974"]
    B --> C["CAS ttbat_lock @ H+0x60 — acquired ✅"]

    subgraph CS["ttbat_lock held — exact span unconfirmed ❓"]
        D["resolve slot for context id<br/>slot array @ H+0x78 ❓"]
        E["validate slot state<br/>enabled flag @ H+0x80"]
        F["mutate 16-byte slot entry"]
        G["tlbi for the affected range"]
        HH["write context_id = 0xFFFF<br/>*(H+0x138)+0x18"]
        D --> E
        E --> F
        F --> G
        G --> HH
    end

    C --> D
    HH --> I["release ttbat_lock"]
    I --> J["return to kernel · sync completes"]

    T["RTK peer-1 Dekker holder"]
    T -. "not excluded by ttbat_lock ⚠️" .-> F
    T -. "not excluded by ttbat_lock ⚠️" .-> HH
```

The publication-level claim is only "the function takes `ttbat_lock` at `H+0x60`". **Which of the steps in the box sit inside that critical section is not yet mapped** (❓, §7). If the `tlbi` and the `context_id` write happen *after* the lock is dropped, the window is much larger than the optimistic reading.

### 4.4. The RTK side: what the Dekker lock protects

```text
; wrapper at 0xfffffc000005C7F4, shared by idle / wake / flush_request
add  x0, x0, #0x10        ; x0 = &lock   (state_object + 0x10)
mov  w1, #1               ; peer id = 1
b    _dekkerlock_lock

; conceptual algorithm, consistent with the layout at +0x10
;   +0x0 flag[0] (byte) · +0x1 flag[1] (byte) · +0x2 padding · +0x4 turn (u32)
acquire(peer):
    flag[peer] = 1
    while flag[1 - peer] != 0:
        if turn != peer:
            flag[peer] = 0
            spin while turn != peer        ; bounded — 27.2 SPTM side uses 0x3D40 ticks
            flag[peer] = 1
release(peer):
    turn = 1 - peer
    flag[peer] = 0
```

The algorithm itself is inferred from the lock layout plus the 15,680-tick timeout constant found in the 27.2 SPTM code (⚠️) — the blobs were not fully decompiled. What matters for this research is narrower and certain: **peer 1 exists, `_dekkerlock_lock` spins on peer 0, and in 27.0.1 nothing in SPTM ever sets peer 0's flag.** The protocol has a vacant seat that SPTM does not sit in.

### 4.5. Where the two domains overlap

```mermaid
sequenceDiagram
    autonumber
    participant S as SPTM · GL2
    participant T as shared UAT state
    participant R as AGX RTK · firmware

    par Thread 1 — queue teardown, ioctl 0xBEE1
        S->>S: CAS ttbat_lock @ H+0x60 — acquired
        S->>T: mutate 16-byte slot @ H+0x78
        S->>T: tlbi, outer range
        S->>T: context_id = 0xFFFF @ *(H+0x138)+0x18
        S->>S: release ttbat_lock
    and Thread 2 — GPU idle, then wake
        R->>R: _dekkerlock_lock, peer 1 — peer0 flag is 0, enter
        R->>T: state+0x638, +0x11, +0x14
        R->>R: _dekkerlock_unlock, turn = 0
    end
    Note over S,R: two locks, no common owner — the overlap is unguarded
```

```text
  SPTM ──holds──▶ ttbat_lock (H+0x60)      RTK ──holds──▶ Dekker (state+0x10)
                         │                                      │
                         └──────── both claim to guard ─────────┘
                                            │
                                            ▼
                                    shared UAT state
                     no edge connects the two locks ⇒ neither excludes the other
```

Both regions can be live at the same time. That overlap is the hypothesis; it is not yet an exploit, because SPTM's post-conditions still have to hold on the way out — and the 36 `VIOLATION_UAT` strings are the assertion messages that fire when they do not.

The 27.2 change is the strongest evidence that the overlap is real rather than stylistic: Apple never documented it, but added exactly the missing half of the protocol on the SPTM side.

### 4.6. Which path reaches SPTM at all

```mermaid
flowchart TD
    A["AGXGartG16 · set / remove Context ID<br/>sub_fffffff0083B6A4C"] --> B{"byte @ 0xfffffff00B3F5DE8<br/>bit 0"}
    B -- "1" --> C["IOUAT path<br/>removeClientContextID 0xAFAB72C<br/>setClientContextID 0xAFAB5EC"]
    C --> D["SPTM GL2<br/>sptm_uat_remove_ctx_id"]
    B -- "0" --> E["AGX-internal path<br/>0xfffffff0083C9C40 / 0xfffffff0083C9E20"]
    E -. "likely inside the AGX/RTK domain ⚠️" .-> F["RTK firmware · Dekker lock"]
    D -. "separate lock domain" .-> F
```

**Design consequence** (⚠️ inference from the two branches above): the race needs the mode flag byte to be in IOUAT mode (`bit 0 = 1`) at the moment the teardown runs. In the other mode both threads live in the AGX/RTK domain and the Dekker lock does its job. A trigger that does not control that byte is not testing the hypothesis, it is testing AGX's own locking.

### 4.7. What 27.2 changes

```mermaid
flowchart LR
    subgraph A27["27.0.1"]
        A1["6 UAT functions<br/>remove_ctx_id + 5 more"] --> A2["ttbat_lock only<br/>H+0x60"]
    end

    subgraph B27["27.2"]
        B1["same 6 UAT functions"] --> B2["uat_dekkerlock_lock"]
        B1 --> B3["uat_dekker_gate_lock"]
        B1 --> B4["uat_sync_outer_tlb_sapt_flush"]
        B5["DeviceTree<br/>verify-gmmu-tlbis-at-sync"] --> B2
        B2 --> B4
    end

    A2 -. "no cross-domain exclusion" .-> C["RTK Dekker · peer 1"]
    B2 -. "SPTM now claims a peer — id unknown ❓" .-> C
```

`uat_dekker_gate_lock` is a second lock layered on top of the per-function Dekker acquire; whether it is a global gate around the UAT table or a per-slot gate is not established (❓). `uat_sync_outer_tlb_sapt_flush` plus the `verify-gmmu-tlbis-at-sync` property reads like a flush-ordering fix for the `tlbi` in §4.3 — i.e. Apple closed both the lock gap *and* a TLB-sync gap in the same change.

### 4.8. How the kernel enters SPTM

SPTM is not a thread and not a daemon. It is entered *synchronously from EL1*: the kernel calls in, GL2 runs the handler on that core, and the call returns before the kernel continues. Everything about the race follows from that shape:

```mermaid
sequenceDiagram
    autonumber
    participant K as EL1 kernel · IOUAT
    participant E as GL2 SPTM entry
    participant T as GL2 UAT handler

    K->>E: synchronous firmware call, ioctl 0xBEE1
    Note over E: call gate / SVC stub<br/>not yet identified ❓
    E->>T: dispatch ep11 · sptm_uat_remove_ctx_id
    T->>T: CAS ttbat_lock @ H+0x60
    T->>T: slot · tlbi · context_id = 0xFFFF
    T->>T: release ttbat_lock
    T-->>E: return
    E-->>K: EL1 resumes, ioctl returns
    Note over K,T: the whole GL2 leg is one non-preemptible<br/>transaction on this core ⚠️
```

```text
EL1 kernel core A                            GL2 SPTM (same core A)
─────────────────                            ───────────────────────
ioctl 0xBEE1
 └─ removeClientContextID ──── enter GL2 ───▶ entry stub ❓
                                              dispatch ep11 ❓
                                              sptm_uat_remove_ctx_id
                                                ├─ CAS H+0x60
                                                ├─ slot / context_id
                                                └─ tlbi
 ◀──────────────────────────── return ────────┘

core B / GPU complex                         RTK firmware (asynchronous)
─────────────────────                        ──────────────────────────
GPU work, then idle ───────────────────────▶ __rtk_mmu_uat_idle
                                               └─ Dekker lock, peer 1
                                            __rtk_mmu_uat_wake
```

Two consequences, both used later in this document:

- **The SPTM leg cannot be preempted from inside GL2** ⚠️. So the window is not "long"; it is a few hundred instructions on core A. Concurrency comes from a *different* domain making progress against the same memory in wall-clock time — which is why the RTK path (§4.4) matters and a second SPTM call does not.
- **The endpoint numbers (ep7, ep9, ep11) are from the analysis notes, not from a dumped dispatch table** ❓. The three handlers in question are `sptm_uat_prepare_fw_unmap_continue` (ep7), `uat_state_get_root_table_paddr` (ep9) and `sptm_uat_remove_ctx_id` (ep11); the remaining UAT endpoints and their numbering are unmapped.

### 4.9. SPTM boot order, and where the 27.2 deltas land

The patchfinder located five functions in both builds (§3.1). Their offsets give a rough image order, but the **call order below is a reconstruction from role names and offsets, not a traced call graph** ❓:

```mermaid
flowchart TD
    B0["bootstrap<br/>payload loaded, GL2 up"] --> B1["bootstrap_unmap<br/>0xBBB20 → 0xBC6E4 (+0xBC4)"]
    B1 --> B2["sptm_init<br/>0xAE468 → 0xAEDCC (+0x964)"]
    B2 --> B3["sptm_determine_kernel_ctrr<br/>0xAEEB4 → 0xAF818 (+0x964)"]
    B2 --> B4["cpu_lock_system_registers<br/>0xB0654 → 0xB10E4 (+0xA90)"]
    B4 --> B5["ctrr_lock_boot<br/>0xB2074 → 0xB2B04 (+0xA90)"]
    B3 --> B6["steady state<br/>UAT endpoints live · §4.8"]
    B5 --> B6
    B6 -. "27.2 only" .-> D1["uat_dekkerlock_lock<br/>uat_dekker_gate_lock<br/>uat_sync_outer_tlb_sapt_flush"]
```

```text
delta groups   27.0.1     27.2       shift     what sits there
─────────────────────────────────────────────────────────────────
 group 1      0xAE468   0xAEDCC     +0x964    sptm_init + determine_kernel_ctrr
 group 2      0xB0654   0xB10E4     +0xA90    cpu_lock_system_registers + ctrr_lock_boot
 group 3      0xBBB20   0xBC6E4     +0xBC4    bootstrap_unmap
                      ↑ three distinct shifts ⇒ code was inserted in
                        three separate places, not one contiguous blob
```

The three different deltas are themselves a finding: Apple's 27.2 change is not one patch applied at one site. Something grew between group 1 and group 2 (`0xA90 - 0x964 = 0x12C` bytes), and again between group 2 and group 3 (`0xBC4 - 0xA90 = 0x134` bytes). In a payload whose total size did not change, that implies insertion plus reclamation of padding elsewhere.

`cpu_lock_system_registers` and `ctrr_lock_boot` are the system-register / CTRR lockdown path, not the UAT path — they are here because the patchfinder emits them as anchors, and because their 14 `MSR CTRR_*_EL2` sites give the diff a second, independent reference point. They are **not** part of the race.

### 4.10. Context-ID / slot lifecycle — the state a race would corrupt

The telemetry counters (`UAT_UNMAP_MARKED`, `UAT_UNMAP_UNMARKED`, `UAT_UNMAP_PROCESSED`) name the phases the UAT state machine goes through. The diagram below maps those names onto the fields in §4.2; the *bit layout* of a slot is still unknown ❓, but the phases are what the counters say they are ✅:

```mermaid
stateDiagram-v2
    [*] --> Free
    Free --> Allocated: setClientContextID<br/>ioctl SET_CONTEXT_ID
    Allocated --> Mapped: GPU map, root table published
    Mapped --> Marked: unmap requested<br/>UAT_UNMAP_MARKED++
    Marked --> Processed: SPTM validated and applied<br/>UAT_UNMAP_PROCESSED++
    Marked --> Unmarked: request withdrawn / task died<br/>UAT_UNMAP_UNMARKED++
    Unmarked --> Mapped
    Processed --> Free: removeClientContextID<br/>context_id = 0xFFFF
    Free --> [*]

    note right of Marked
        the interesting state:
        kernel expects THIS core to finish it
        while RTK may touch state+0x638 ⚠️
    end note
```

Read against §3.1: `context_id = 0xFFFF` is the "slot is dead" marker, `H+0x80` holds the per-slot enabled flags, `H+0x82` the 16-bit counters that back the three telemetry events. A race that lands between `Marked` and `Processed` is the one worth chasing, because that is where SPTM's post-condition (`slot state == what the request implied`) is checked on the way out — see §4.11.

```text
   telemetry as a race detector (read-only, no KRW needed):

   UAT_UNMAP_MARKED  ──▶  UAT_UNMAP_PROCESSED      healthy: MARKED == PROCESSED
   UAT_UNMAP_MARKED  ──▶  UAT_UNMAP_UNMARKED       healthy: explicit withdrawal
   MARKED  -  PROCESSED  -  UNMARKED  > 0          ⚠️ slots left in flight
```

That last line is the cheapest signal available on a stock device: if the three counters drift apart under concurrent queue-teardown + GPU idle/wake, something is being left in flight. It does not prove corruption, but it says where to point the KRW observer.

### 4.11. The failure path: when `VIOLATION_UAT` fires

36 `VIOLATION_UAT` strings exist in both builds, unchanged. They are the post-condition checks — the thing that turns a corrupting interleaving into a panic instead of a primitive:

```mermaid
flowchart TD
    A["handler finishes its mutation<br/>§4.3 / §4.10"] --> B{"post-condition check<br/>slot consistent with request?"}
    B -- "yes" --> C["release ttbat_lock<br/>return to EL1 ✅"]
    B -- "no" --> D["VIOLATION_UAT string selected<br/>one of 36"]
    D --> E["violation raised in GL2"]
    E --> F["panic · device reboots ⚠️"]
    F --> G["you learned: the window is reachable"]
    G --> H["but you have no primitive —<br/>this is SPTM working, not failing"]

    C --> I["ioctl returns 0"]
    I --> J["next step: observe slot state via KRW<br/>§6 stage 1"]
```

```text
  reachable window  ──┬──▶  post-condition holds   ──▶  silent success  (goal)
                      └──▶  post-condition breaks  ──▶  VIOLATION_UAT  (panic)

  the whole research question is whether a third exit exists:
  a state the check accepts but the attacker chose.
```

**Practical reading:** a panic is a *positive* timing result and a *negative* exploitation result. Log which string fired — with 36 of them, the message identifies which invariant was violated, which pins down which step of §4.3 was interleaved. That is why stage 4 of §6 says "keep panic logs"; the string is the only free feedback channel you get.

### 4.12. The fixed path in 27.2

What the patched build does around the same UAT handler, based on the three new symbols, the six mutated functions and the `0x3D40` timeout:

```mermaid
sequenceDiagram
    autonumber
    participant K as EL1 kernel
    participant S as GL2 SPTM 27.2
    participant L as dekker lock
    participant R as RTK peer 1

    K->>S: ioctl 0xBEE1, ep11
    S->>L: uat_dekkerlock_lock, peer id ❓
    Note over L: bounded spin, timeout 0x3D40 = 15,680 ticks
    alt peer 1 holds the lock
        S->>S: wait, then retry ⚠️
    else lock acquired
        S->>S: uat_dekker_gate_lock, global or per-slot ❓
        S->>S: slot / context_id mutation
        S->>S: uat_sync_outer_tlb_sapt_flush
        S->>S: tlbi, then verify-gmmu-tlbis-at-sync
        S->>L: release
    end
    S-->>K: return

    R->>L: __rtk_mmu_uat_idle, peer 1
    Note over R,L: now mutually excluded —<br/>the vacant seat from §4.4 is gone
```

```text
   27.0.1                          27.2
   ──────                          ────
   SPTM: ttbat_lock ─┐             SPTM: dekker(peer ❓) ─┐
   RTK : dekker(1) ──┤             RTK : dekker(1) ───────┤
                     │                                     │
              no common lock                        one common lock
                     │                                     │
                     ▼                                     ▼
              overlap possible                      overlap closed
```

Two details worth noting for anyone diffing this themselves:

- The timeout is a **bounded** spin (`0x3D40` ticks), so the fixed path can also fail open or fail closed under contention. Which of the two it does on timeout is not established ❓ — and if it proceeds anyway, the "fix" narrows the window rather than closing it, which would keep the 27.0.1 question alive on 27.2.
- `uat_sync_outer_tlb_sapt_flush` is a *flush* symbol sitting next to the *lock* symbols, and the DT property gates TLB sync verification. That pairing suggests 27.2 addresses two independent defects: the missing lock, and the ordering of the outer TLB flush relative to the SA PT update. Only the first is in scope here.


---

## 5. Race hypothesis

| | Thread 1 (SPTM path) | Thread 2 (AGX RTK path) |
|---|---|---|
| Userland trigger | Create/destroy a GPU command queue or context (`IOGPUDeviceUserClient` / Metal), or kill a GPU client task | Submit GPU work, let it idle past the configured idle-off timers, then wake it with a new submission |
| Kernel path | `AGXGartG16` (`0x83B6A4C`) → `removeClientContextID` (`0xAFAB72C`) → ioctl `0xBEE1` | `AGXFirmwareKextRTBuddy::powerStateChange` (`0x83132BC`) → RTBuddy message |
| Firmware execution | SPTM `sptm_uat_remove_ctx_id` — holds only `ttbat_lock` at `H+0x60`, no Dekker participation | RTK `__rtk_mmu_uat_idle` / `wake` — holds Dekker peer 1 at `state+0x10` |
| Shared state touched | slot array (`H+0x78`), `context_id = 0xFFFF`, `tlbi` | `state+0x638`, `+0x11`, `+0x14` |

**Expectation:** interleaved writes from both domains on shared UAT state (timeline in §4.5).

```text
time ──────────────────────────────────────────────────────────────────▶

core A · SPTM call
  ioctl 0xBEE1 ████████████████████████████████████████ ioctl returns
               ╰─ CAS H+0x60 ╯╰── slot · tlbi · ctx=0xFFFF ──╯╰ release ╯
                                          ▲
                          window of interest ──╯

GPU / RTK side (asynchronous, other core)
  idle timer expires ······┤██████ __rtk_mmu_uat_idle ██████├······ wake
                             Dekker peer 1 held            post-condition
                                                            sees a slot that
                                                            no longer matches
  ↑ if this block overlaps the ▲ above  →  §4.11 failure path  →  panic
  ↑ if it lands before or after          →  §4.10 state stays consistent
```

**Expectation restated as a question:** can the RTK block be made to land inside the SPTM block deliberately, and can the resulting slot state still pass the post-condition check? Everything in §6 is a way of answering that with instrumentation rather than luck.

**Pitfall:** naive racing trips SPTM's internal assertions and panics the device. That demonstrates SPTM's *defences*, not a bypass. Getting further requires either much tighter timing or a KRW-assisted restore of the state SPTM expects to find, so the interleaving survives validation.

**What would count as success:** a repeatable window in which a slot/`context_id` is left in an attacker-chosen state across the `H+0x60` critical section, without panicking — and the resulting translation behaviour is observable from a GPU client.

---

## 6. Staged testing plan

1. **Baseline, read-only.** With Terminus KRW (from a supported jailbroken/developer setup), read the mode flag at `0xfffffff00B3F5DE8`, the `H` pointer at `0xfffffff0270921B8`, then `H+0x60`, slot array, `+0x138`/`+0x148` and `context_id`. Record values at idle and under load.
2. **Single-thread trigger.** Run only the queue/context create-destroy loop; confirm `ttbat_lock` and `context_id` change as expected, and that no other domain is disturbed.
3. **Idle/wake timing.** Measure the real GPU idle timers on-device (DT properties above) and build a controlled idle→wake loop. Log timestamps at millisecond granularity.
4. **Controlled concurrent race.** Both threads, hard timeouts, low iteration count, and a KRW observer polling shared state. Stop at the first anomaly; keep panic logs.
5. **Secondary GPU PTE vector.** Analyse AGX microPPL in `armfw_g16p.im4p` for GPU-initiated PTE writes that reach memory without a panic — independent of the SPTM race.

Every stage should be run on hardware you own and can DFU-restore.

---

## 7. Verification status and open questions

**Claims that need re-derivation before publication (❓ above):**

- `H+0x78` → `H+0x148` slot-array pointer shift (all other rows shift by `+0x10`).
- Whether the 27.2 gate flag at `H+0x648` is the same word the RTK side writes at `state+0x638` (§4.2).
- Exact critical-section boundary in `sptm_uat_remove_ctx_id`: are the `tlbi` and the `context_id = 0xFFFF` write inside `ttbat_lock`, or issued after it is released? (§4.3)
- The SPTM entry stub and the endpoint dispatch table behind the `ep7` / `ep9` / `ep11` tags (§4.8). Until that table is dumped, "endpoint" here means "handler the notes tagged as such", nothing more.
- The call order in §4.9 — reconstructed from offsets and role names, not traced.
- The per-slot bit layout behind the `Free → Allocated → Mapped → Marked → Processed` states in §4.10; only the counter names are established.
- What the 27.2 Dekker path does when the `0x3D40` tick timeout expires — abort, retry, or proceed unlocked (§4.12). If it proceeds, the fix narrows rather than closes the window.
- Whether `state_object` and `H` alias any memory at all. The alias is inferred from matching roles and from the RTK patchbay symbols (`__rtk_patch_uat_ppl_shared_base`, `__rtk_patch_uat_ppl_shared_l2_phys`), **not** proven by pointer tracking.
- Whether SPTM in 27.2 claims a Dekker peer ID, and whether `uat_dekker_gate_lock` is a global gate or a per-slot gate (§4.7).
- The AGX blob split (two equal `0x129D90` spans).
- Subclass vtable address width (`0x7DCxxxx` vs `0xFFFFF007DCxxxx`).

**Open questions for the community:**

- Exact `IOGPUDeviceUserClient` external-method selectors for `s_new_command_queue`, `s_delete_command_queue` and `s_destroy_io_command_queue` — parse the `IOExternalMethodDispatch` table in `IOGPUFamily`.
- A reliable userland trigger for `powerStateChange` / GPU idle-wake that does not require special entitlements.
- How to keep SPTM's assertions satisfied during a winning interleaving (turn a panic into a clean slot/PTE primitive).
- GPU-initiated PTE writes: bypassing AGX microPPL on A17 Pro.

Đoạn bạn dán bị lỗi encoding (mojibake: `в†’`, `в”њв”Ђв”Ђ`, `вЂ”`) và đang thiếu các file PoC mới (`sptm_poc.h`, `sptm_race_poc.c`, `poc/README.md`), cũng như chưa có phần ghi công tác giả/nghiên cứu. Ngoài ra mục 9 có vài lỗi lệnh nhỏ (`fetch_artifacts.sh 24A446`, địa chỉ `0xFFFFF0083B6A4C` bị thiếu số `f`).

Dưới đây là bản thay thế chuẩn UTF-8 cho **mục 8, 9, 10 và thêm mục 11 (Authors & Credits)** để bạn dán đè vào `README.md`.

---

## 8. Repository layout

### 8.1. Files intended for the repo

| Path | Purpose |
|---|---|
| `README.md` | This document |
| `.gitignore` | Blocks Apple binaries (`*.im4p`, `*.raw`, `*.bin`, `*.ipsw`, `kernelcache*`, etc.) |
| `scripts/dec.py` | IM4P → Mach-O decompressor (`libcompression.dylib`) |
| `scripts/find_vtable.py` | Chained-fixup pointer scanner to locate target functions |
| `scripts/chained_fixups.py` | `LC_DYLD_CHAINED_FIXUPS` parser for the kernelcache fileset |
| `scripts/patchfinder_27.0.1.log` | `usbliter8-sptm-patchfinder` output (offsets, addresses) |
| `scripts/patchfinder_27.2.log` | Same, for the patched build (`24B119`) |
| `scripts/fetch_artifacts.sh` | `ipsw extract --remote` commands for `24A446` and `24B119` |
| `analysis/sptm_diff_summary.md` | 27.0.1 vs 27.2 diff (functions, strings, `H` offsets) |
| `analysis/agx_rtk_gxf_code_excerpt.txt` | `__gxf_code` disassembly excerpt (UAT / Dekker) |
| `analysis/kernel_path_offsets.md` | Offsets for IOUAT, `AGXGartG16`, RTBuddy, IOGPUFamily |
| `analysis/call80_summary.txt` | Candidate call-site list, or the generator that produces it |
| `poc/sptm_poc.h` | Shared constants, VAs, state offsets, placeholder selectors |
| `poc/sptm_race_poc.c` | Full 3-thread research harness (churn + idle/wake + KRW observer) |
| `poc/trigger_gpu_queue.c` | Standalone single-thread IOKit GPU queue trigger |
| `poc/krw_baseline.c` | Standalone read-only baseline reader over Terminus KRW |
| `poc/README.md` | PoC usage notes, placeholders to fill, expected outcomes |

### 8.2. Layout

```text
ios27-sptm-agx-uat-race/
├── README.md
├── .gitignore
├── scripts/
│   ├── dec.py
│   ├── find_vtable.py
│   ├── chained_fixups.py
│   ├── fetch_artifacts.sh
│   ├── patchfinder_27.0.1.log
│   └── patchfinder_27.2.log
├── analysis/
│   ├── sptm_diff_summary.md
│   ├── agx_rtk_gxf_code_excerpt.txt
│   ├── kernel_path_offsets.md
│   └── call80_summary.txt
└── poc/
    ├── sptm_poc.h
    ├── sptm_race_poc.c
    ├── trigger_gpu_queue.c
    ├── krw_baseline.c
    └── README.md
```

---

## 9. Reproducing the artifacts

Prerequisites: Python 3.10+, the `ipsw` tool (`brew install blacktop/tap/ipsw`), and access to Apple CDN for `iPhone16,2` build `24A446` (27.0.1) and `24B119` (27.2).

```bash
# 1. Fetch the components used in this analysis (no Apple binaries are stored in this repo)
chmod +x scripts/fetch_artifacts.sh
./scripts/fetch_artifacts.sh

# 2. Decompress SPTM payloads (27.0.1 and 27.2)
python3 scripts/dec.py fw/24A446/*/Firmware/sptm.t8122.release.im4p sptm.raw
python3 scripts/dec.py fw/24B119/*/Firmware/sptm.t8122.release.im4p sptm_272.raw

# 3. Run the SPTM patchfinder for both builds
git clone https://github.com/Leeksov/usbliter8-sptm-patchfinder
(
  cd usbliter8-sptm-patchfinder
  python3 sptm_patchfinder.py ../sptm.raw ../sptm_patched.raw \
    > ../scripts/patchfinder_27.0.1.log 2>&1
  python3 sptm_patchfinder.py ../sptm_272.raw ../sptm_272_patched.raw \
    > ../scripts/patchfinder_27.2.log 2>&1
)

# 4. Locate target functions in the kernelcache via chained fixups
#    (example: AGXGartG16::setContextID at 0xfffffff0083b6a4c)
python3 scripts/find_vtable.py \
  fw_kernel/24A446__iPhone16,2/kernelcache.release.iPhone16,2 \
  0xfffffff0083b6a4c
```

No step in this repository requires a patched device or kernel write access. Only the optional on-device stages (KRW baseline and race testing) require an A17 Pro device running iOS 27.0.1 with a working Terminus KRW primitive; those steps are intentionally left as skeletons under `poc/`.

---

## 10. Legal & responsible disclosure

This is defensive security research: it documents a mitigable locking gap (`SPTM UAT` vs `AGX RTK` Dekker) and the vendor fix introduced in iOS 27.2. It intentionally contains no working exploit or full chain.

- **No Apple binaries are distributed here.** Every artifact is reproduced locally from an IPSW obtained by the user.
- **Do not test on hardware you do not own.** A panic during GPU teardown/context removal can leave a device in a boot loop requiring a DFU restore, and because `27.0.1` is unsigned, restoring may force an upgrade to a patched build (27.2+) and lose the research window. Back up first and confirm DFU restore capability.
- **Panic ≠ bypass.** Triggering an SPTM assertion only proves the path was hit; it does not constitute a bypass. A real primitive requires controlled state mutation without panic.
- If you believe you have a working SPTM bypass or a full chain, follow coordinated disclosure with Apple Security Research (`security.apple.com` / `product-security@apple.com`) before publishing details.

---

## 11. Authors & Credits

### Primary research & repository
- **dunkeyyfong** — static analysis of SPTM 27.0.1 vs 27.2 (`t8122`), diff of UAT/Dekker locking paths, AGX RTK firmware (`armfw_g16p.im4p`) analysis, kernel call-chain reconstruction (`IOUAT` → `AGXGartG16` → `removeClientContextID`), and PoC skeleton assembly.
### Moral support & clout
- **hhnios** — no commits, no offsets, 100% moral support and clout farming.

### Prior work & references
This research builds on several public projects and write-ups; credit goes to their authors:

- **usbliter8 / Leeksov** — `usbliter8-sptm-patchfinder`, used to locate CTRR lock functions and the 14 `MSR CTRR_*_EL2` sites in SPTM.
- **The Revealer Project** (0xjohnny, forcequitOS, htrowii, weezerOSINT, et al.) — **Terminus** (ANE-based kernel read/write primitive on iOS 27 / A17 Pro), which provides the KRW baseline used by `poc/krw_baseline.c`.
- **Moritz Steffin & Jiska Classen** — iOS 18 SPTM/TXM architecture study explaining GENTER/GL2 dispatch and TXM domains.
- **8kSec Research** — *SPTM and TXM Explained* (Part 1), useful context on page-table protection, code-signing, and SPTM/TXM separation.
- **Community patch-diff reports on iOS 27.2 beta 3** — identifying the addition of `uat_sync_outer_tlb_sapt_flush`, `uat_dekkerlock_lock`, `uat_dekker_gate_lock`, and the `verify-gmmu-tlbis-at-sync` DeviceTree property.

### Contributions
Pull requests, corrections to offsets/selectors, and additional on-device timing measurements are welcome. Please include:
- target build (`24A446` vs `24B119`),
- VA / file offset and Mach-O UUID (`4060C064-49CF-CA7A-653B-8AE3B2524400` for outer kernelcache),
- text-only disassembly excerpts or reproduction commands,
- no Apple binaries, no personal identifiers (UDID/ECID/serial).