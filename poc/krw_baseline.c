/*
 * krw_baseline.c — standalone read-only baseline dumper via Terminus KRW.
 * Uses offsets/macros from sptm_poc.h.
 *
 * Build: link against your Terminus KRW API or provide strong symbols.
 */

#include <stdio.h>
#include <stdint.h>
#include <unistd.h>
#include "sptm_poc.h"

/* Weak stubs — replace/override with real Terminus KRW bindings. */
__attribute__((weak)) int      krw_init(void)                      { return -1; }
__attribute__((weak)) int      krw_read_u8 (uint64_t a, uint8_t  *o){ (void)a;(void)o; return -1; }
__attribute__((weak)) int      krw_read_u32(uint64_t a, uint32_t *o){ (void)a;(void)o; return -1; }
__attribute__((weak)) int      krw_read_u64(uint64_t a, uint64_t *o){ (void)a;(void)o; return -1; }
__attribute__((weak)) uint64_t krw_kernel_slide(void)              { return 0; }

static void dump_once(void) {
    uint64_t slide = krw_kernel_slide();

    uint8_t agx_flag = 0;
    uint64_t flag_addr = slide + OFF_AGX_UAT_MODE_FLAG;
    if (krw_read_u8(flag_addr, &agx_flag) != 0) {
        printf("AGX flag read failed @ %#llx\n", (unsigned long long)flag_addr);
        return;
    }
    printf("AGX UAT mode flag @ %#llx = 0x%02x (bit0=%d)\n",
           (unsigned long long)flag_addr, agx_flag, agx_flag & 1);

    uint64_t H = 0;
    if (krw_read_u64(VA_SPTM_STATE_PTR, &H) != 0 || H == 0) {
        printf("SPTM state H read failed\n");
        return;
    }

    uint32_t ttbat = 0, ctx_id = 0xffffffff;
    uint64_t slots = 0, ctx_ptr = 0;
    uint8_t  enabled = 0, verify = 0;

    krw_read_u32(H + H_TTBAT_LOCK,    &ttbat);
    krw_read_u64(H + H_SLOT_ARRAY,    &slots);
    krw_read_u8 (H + H_ENABLED_BYTE,  &enabled);
    krw_read_u64(H + H_CTX_PTR,       &ctx_ptr);
    krw_read_u8 (H + H_VERIFY_FLAG,   &verify);
    if (ctx_ptr) krw_read_u32(ctx_ptr + H_CTX_ID_OFF, &ctx_id);

    printf("H=%#llx ttbat=%#x enabled=%#x verify=%#x\n",
           (unsigned long long)H, ttbat, enabled, verify);
    printf("slots=%#llx ctx_ptr=%#llx ctx_id=%#x\n",
           (unsigned long long)slots,
           (unsigned long long)ctx_ptr, ctx_id);
}

int main(void) {
    if (krw_init() != 0) {
        fprintf(stderr, "krw_init failed; Terminus KRW must be active.\n");
        return 1;
    }
    for (int i = 0; i < 3; i++) {
        printf("---- baseline %d ----\n", i);
        dump_once();
        usleep(500000);
    }
    return 0;
}