# PoC Directory — Read Before Running

This directory contains **research skeletons**, not a working exploit.

## Files

- `sptm_poc.h` — constants, offsets, function VAs, placeholders for IOKit selectors.
- `sptm_race_poc.c` — main harness: baseline reader, GPU queue churn thread,
  GPU idle/wake thread, KRW observer, checkpoint for panic detection.
- `trigger_gpu_queue.c` — minimal single-thread IOKit trigger (see earlier script).
- `krw_baseline.c` — standalone read-only KRW baseline (integrates with Terminus).

## Known unknowns (please fill in)

1. **IOGPUDeviceUserClient selectors** (`SEL_*` macros in `sptm_poc.h`).
   They are placeholders. Derive the real values from the
   `IOExternalMethodDispatch` table in `com.apple.iokit.IOGPUFamily`:
   - Look near the strings `s_new_command_queue`, `s_delete_command_queue`,
     `s_create_io_command_queue`, `s_destroy_io_command_queue`.
   - Each dispatch entry is 24 bytes (function ptr + 5 x uint32).
   - Selector index = entry order in the table.
2. **Terminus KRW binding**.
   Provide real symbols matching `krw_init`, `krw_read_u8/u32/u64`,
   `krw_kernel_slide`. The current symbols are weak stubs.
3. **GPU idle/wake timing**.
   The default idle delay is 200 ms. Real timers live in DeviceTree under
   `/device-tree/arm-io/sgx` (`gpu-idle-off-delay-ms`, `gpu-fender-idle-off
   -delay-ms`, `gpu-fw-early-wake-timeout-ms`). On the target device, dump
   those values and tune `DEFAULT_IDLE_DELAY_US`.
4. **SPTM state sanity heuristics**.
   The current `postflight()` only checks:
   - `enabled` byte stays 1
   - `ttbat_lock` returns to baseline (0)
   It does not yet detect an actual race win. Contributors should extend this
   using the slot array and `ctx_id` to detect a cross-domain overwrite.

## Running safely

1. Confirm `flag @ 0xb3f5de8 & 1 == 1` (SPTM path active).
2. Backup the device, confirm DFU restore works.
3. Run with short timeout, low iteration count, KRW observer only.
4. If the device panics, **capture the panic log before reboot**.
5. A panic is not a bypass: it means SPTM caught the invariant violation.
   The goal is a **clean state mutation without panic**.

## Expected outcome on 27.0.1

With placeholder selectors, the PoC will fail cleanly at
`IOServiceOpen` / `IOConnectCallScalarMethod` and print
`RESULT: no state mutation observed`.

Once real selectors and timing are filled in, running the race on 27.0.1
is **expected to panic** during early experiments. That is the intended
starting signal: it confirms the path is hit, and the community can then
refine timing to avoid SPTM's internal assertion.

Compare with 27.2 (`24B119`): the added `uat_dekkerlock_lock` /
`uat_dekker_gate_lock` in SPTM should prevent the race from reaching the
assertion, which is the key validation point.