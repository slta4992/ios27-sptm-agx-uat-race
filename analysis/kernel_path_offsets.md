# Kernel Path Offsets (iOS 27.0.1, iPhone16,2 / 24A446)

All VAs are from the kernelcache fileset. Outer Mach-O base = 0xfffffff007004000;
`com.apple.kernel` fileset entry base = 0xfffffff00700c000.

## 1. IOUAT (in com.apple.kernel)

| Symbol / string | VA / offset |
|---|---|
| `IOUAT %s:%d: *** Removing CTXID for IOUAT object %p` | cstring @ 0x70ba... #0xb96 |
| `IOUAT: failed to call PPL ioctl UAT_PPL_IOCTL_REMOVE_CONTEXT_ID` | cstring @ 0x70ba... #0xbe1 |
| `IOUAT %s:%d: *** The task that owns IOUAT object %p has died` | cstring @ 0x70ba... #0xc28 |
| `taskDied` | `sub_fffffff00afaa538` |
| `commitUnmaps` | `sub_fffffff00afaa700` |
| `removeClientContextID` | `sub_fffffff00afab72c` |
| `setClientContextID` | `sub_fffffff00afab5ec` |
| ioctl `UAT_PPL_IOCTL_REMOVE_CONTEXT_ID` | `w1 = 0xbee1` |
| ioctl `UAT_PPL_IOCTL_SET_CONTEXT_ID` | `w1 = 0xb...` (in setClientContextID) |

`removeClientContextID` call sequence:
ldr x0, [x19, #0x20]
ldr x8, [x0]
ldr x8, [x8, #0x48]
mov w1, #0xbee1
mov x2..x5, #0
mov x17, #0x5070
blraa x8, x17

On error: logs `"IOUAT: failed to call PPL ioctl UAT_PPL_IOCTL_REMOVE_CONTEXT_ID"`.

## 2. AGXSecureGart / AGXGartG16 (in com.apple.AGXG16P)

| Symbol | VA |
|---|---|
| `AGXGartG16` init | `0xfffffff00838e180` |
| object size | `0x2f8` |
| vtable (primary) | `0xfffffff007dc1000` |
| vtable override for AGXGartG16 | `0xfffffff007dc1118` |
| slot `+0x80` (`setContextID`) | `sub_fffffff0083b6a4c` |
| slot `+0x88` (`unmap`) | `sub_fffffff0083b692c` |
| mode flag global | `0xfffffff00b3f5de8` (byte, bit0 = 1 → IOUAT/SPTM path) |
| IOUAT/PPL struct ptr | `[x19, #0x2c8]` (`+0x10` IOUAT, `+0x18` AGX internal) |
| current ctx ID | `[x19, #0x1e8]` |
| ctx_id inside IOUAT struct | `[ptr + 0x18]` |

Call paths inside `sub_fffffff0083b6a4c`:
- `[0xb3f5de8] & 1` = 1 → `bl 0xfffffff00afab72c` (remove) / `bl 0xfffffff00afab5ec` (set)
- `[0xb3f5de8] & 1` = 0 → `bl 0xfffffff0083c9c40` / `bl 0xfffffff0083c9e20`

## 3. AGX RTBuddy (in com.apple.AGXFirmwareKextG16PRTBuddy)

| Symbol / string | VA |
|---|---|
| `AGXFirmwareKextRTBuddy::powerStateChange` | `0xfffffff0083132bc` |
| `AGXFirmwareKextRTBuddy::powerStateChangeGated` | `0xfffffff0083136cc` |
| "Power state change to Sleep did not complete!" | cstring in agxrtbuddy |
| "Error, trying to change power state with disabled fender power management!" | cstring |
| "Scheduler work queues disabled but command submission is still enabled" | cstring |

DT / tunable names (in AGXG16P):
- `gpu-idle-off-delay-ms`
- `gpu-fender-idle-off-delay-ms`
- `gpu-fw-early-wake-timeout-ms`

## 4. IOGPUDeviceUserClient (in com.apple.iokit.IOGPUFamily)

External methods (IOExternalMethodDispatch table):
- `s_new_command_queue`
- `s_delete_command_queue`
- `s_create_io_command_queue`
- `s_destroy_io_command_queue`
- `s_create_io_command_buffer`
- `s_destroy_io_command_buffer`
- `IOGPU::terminateQueues()` @ `0xfffffff009d64e5c`

Telemetry counters (sysctl):
- `kern.sptm.event_counters.UAT_UNMAP_PROCESSED`
- `kern.sptm.event_counters.UAT_UNMAP_MARKED`
- `kern.sptm.event_counters.UAT_UNMAP_UNMARKED`

## 5. SPTM UAT State (in SPTM, VA base 0xfffffff027000000)

| Item | VA / offset |
|---|---|
| SPTM state object pointer global | `0xfffffff0270921b8` |
| SPTM state object (H) | value at above, unknown static |
| `sptm_uat_remove_ctx_id` | `sub_fffffff0270ac974` |
| `sptm_uat_prepare_fw_unmap_continue` | `sub_fffffff0270ae5f0` |
| `uat_state_get_root_table_paddr` | `sub_fffffff0270af730` |
| `ttbat_lock` in H | `H + 0x60` |
| slot array ptr | `H + 0x78` |
| enabled byte | `H + 0x80` |
| ctx struct ptr | `H + 0x138` (27.2: `+0x148`) |
| ctx_id | `[ctx_ptr + 0x18]` |

## 6. Patchfinder addresses (raw sptm.raw, VA 0xfffffff027000000 base)

See `scripts/patchfinder_27.0.1.log` and `patchfinder_27.2.log`.