#!/usr/bin/env bash
# fetch_artifacts.sh — Reproduce research artifacts from Apple CDN without
# downloading the full 12GB IPSW. Requires: ipsw (brew install blacktop/tap/ipsw)
set -euo pipefail

DEVICE="iPhone16,2"
BUILD_2701="24A446"
BUILD_272="24B119"
URL_2701="https://updates.cdn-apple.com/2026FallFCS/531d0d56-6e43-4fb9-b4ee-abb5aab5c04f/iPhone16,2_27.0.1_24A446_Restore.ipsw"
URL_272="https://updates.cdn-apple.com/2026FallFCS/dcf3b441-e473-4c28-a936-99d6af8c60a2/iPhone16,2_27.2_24B119_Restore.ipsw"

mkdir -p fw/24A446 fw/24B119 fw_kernel fw_agx kc_im4p

echo "[*] Fetching SPTM + TXM for 27.0.1"
ipsw extract --remote --sptm -o fw/24A446 "$URL_2701" || true
ipsw extract --remote --txm  -o fw/24A446 "$URL_2701" || true

echo "[*] Fetching SPTM + TXM for 27.2"
ipsw extract --remote --sptm -o fw/24B119 "$URL_272" || true
ipsw extract --remote --txm  -o fw/24B119 "$URL_272" || true

echo "[*] Fetching AGX firmware (armfw_g16p) for 27.0.1"
ipsw extract --remote --pattern 'agx' -o fw_agx "$URL_2701" || true

echo "[*] Fetching kernelcache for 27.0.1 (Mach-O outer)"
ipsw extract --remote --kernel -o fw_kernel "$URL_2701" || true

echo "[*] Fetching raw IM4P kernelcache (for Terminus offline)"
ipsw extract --remote --pattern 'kernelcache\.release\.iPhone16,2$' -o kc_im4p "$URL_2701" || true

echo "[*] Done. Inspect:"
find fw fw_kernel fw_agx kc_im4p -maxdepth 4 -type f 2>/dev/null | sed 's/^/  /'

cat <<'EOT'

Next steps (manual, as in README):

  1. Decompress SPTM:
       python3 scripts/dec.py fw/24A446/*/Firmware/sptm.t8122.release.im4p sptm.raw
       python3 scripts/dec.py fw/24B119/*/Firmware/sptm.t8122.release.im4p sptm_272.raw

  2. Run patchfinder:
       git clone https://github.com/Leeksov/usbliter8-sptm-patchfinder
       cd usbliter8-sptm-patchfinder
       python3 sptm_patchfinder.py ../sptm.raw ../sptm_patched.raw
       python3 sptm_patchfinder.py ../sptm_272.raw ../sptm_272_patched.raw

  3. Split AGX firmware:
       ipsw img4 im4p extract fw_agx/*/Firmware/agx/armfw_g16p.im4p -o agx_fw.raw
       # then dd at 0x60 (blob1), 0x129D90+0x60 (blob2), 0x253B80 (blob3)
EOT