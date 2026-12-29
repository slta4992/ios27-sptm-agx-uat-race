# SPTM 27.0.1 vs 27.2 Diff Summary (A17 Pro / t8122)

## Size & Function Count

| | 27.0.1 | 27.2 |
|---|---|---|
| File size | 1,212,448 bytes | 1,212,448 bytes |
| Functions | 567 | 570 (+3) |
| Strings (approx) | 3,646 | 3,724 (+78) |

Note: 27.0.1 and 27.2 beta 1 are byte-identical; all SPTM changes land between beta 1 and beta 3, and remain in 27.2 final (24B119).

## Added Strings (27.2 only)

- `uat_sync_outer_tlb_sapt_flush`
- `uat_dekkerlock_lock`
- `uat_dekker_gate_lock`
- `%s: UAT Dekker lock acquisition timed out after %llu ns (spun for %llu cycles)`
- `%s: UAT Dekker gate acquisition timed out after %llu ns (spun for %llu cycles)`
- `state_object->context_id`
- `verify-gmmu-tlbis-at-sync` (DeviceTree, `/device-tree/arm-io/sgx`)

`VIOLATION_UAT`: 36 occurrences in both versions.

## Function Address Shifts (raw SPTM binary, VA 0xfffffff027000000 base)

| Symbol | 27.0.1 | 27.2 | Delta |
|---|---|---|---|
| `sptm_init` | 0xAE468 | 0xAEDCC | +0x964 |
| `sptm_determine_kernel_ctrr` | 0xAEEB4 | 0xAF818 | +0x964 |
| `cpu_lock_system_registers` | 0xB0654 | 0xB10E4 | +0xA90 |
| `ctrr_lock_boot` | 0xB2074 | 0xB2B04 | +0xA90 |
| `bootstrap_unmap` | 0xBBB20 | 0xBC6E4 | +0xBC4 |

## UAT Functions Mutated in 27.2 (SPTM VA)

| Function (file offset) | Role | Added |
|---|---|---|
| `sub_0xfffffff0270ac974` | `sptm_uat_remove_ctx_id` (ep11) | lock + gate |
| `sub_0xfffffff0270ad4b8` | UAT mutation | lock + gate |
| `sub_0xfffffff0270ae5f0` | `sptm_uat_prepare_fw_unmap_continue` (ep7) | lock + gate |
| `sub_0xfffffff0270af730` | `uat_state_get_root_table_paddr` (ep9) | lock + gate |
| `sub_0xfffffff0270b1bc4` | UAT mutation | gate only |
| `sub_0xfffffff0270eb104` | UAT mutation | lock only |

Each mutated function grows by roughly 95–153 instructions in 27.2.

## Dekker Lock in SPTM 27.2

Path inside `sptm_uat_remove_ctx_id` after acquiring `ttbat_lock`:
1. Read `[x9, #0x10]` (previous lock state)
2. Spin loop on `cntvctss_el0` with deadline computed from `cntfrq_el0`
3. Timeout constant: `mov w9, #0xd40; movk w9, #0x3, lsl #0x10` = `0x3d40` = 15,680 ticks
4. `dmb sy` / `dsb sy` around the gate
5. On timeout: format string `uat_dekkerlock_lock` or `uat_dekker_gate_lock`

27.0.1 has none of this: after `casab` on `ttbat_lock`, it immediately reads
`[x8, #0x78]` (slot array pointer) without spinning, without `dmb sy` gate.

## State Object Offsets

`H = *(uint64_t*)0xfffffff0270921b8`

| Offset | 27.0.1 | 27.2 | Notes |
|---|---|---|---|
| +0x60 | `ttbat_lock` (CAS) | `ttbat_lock` | 4-byte atomic lock |
| +0x78 | slot array ptr | +0x148 | shifted +0x10 |
| +0x80 | enabled byte | enabled byte | |
| +0x82 | 16-bit counters | +0x92 | shifted +0x10 |
| +0x91 | (not used) | Dekker lock byte | new in 27.2 |
| +0x138 | ctx ptr | +0x148 | shifted +0x10 |
| +0x14 | (not used) | gate state word | new in 27.2 |
| +0x648 | `sctlr_el1` in context struct (unrelated to UAT) | gate flag | offset reuse |

## Patchfinder Patches (27.0.1)

| Target | Offset | Patch |
|---|---|---|
| `ctrr_lock_boot` | 0xB2078 | `MOV W0, #1; RET` |
| `cpu_lock_system_registers` | 0xB0658 | `MOV W0, #0; RET` |
| `sptm_determine_kernel_ctrr` | 0xAEEB8 | `MOV W0, #0; RET` |
| 14 CTRR MSR sites | — | left unpatched (patches applied to callers) |