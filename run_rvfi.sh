#!/usr/bin/env bash
# run_rvfi.sh — build & run the 3-SIPP-EM RVFI self-checking testbench under Verilator.
# Compiles three_sipp_em_core with -DRISCV_FORMAL so its RVFI retirement port exists,
# then runs the real three_sipp_em_smoke program and asserts the RVFI invariants.
#   bash run_rvfi.sh        # positive: expect "RVFI: PASS"
#   bash run_rvfi.sh neg    # negative control: expect "RVFI: FAIL"
set -euo pipefail
cd "$(dirname "$0")"
. tests/verdict.sh

TCP=$(find_gcc)
GCC="$TCP-gcc"; OBJCOPY="$TCP-objcopy"
G=shared/three_sipp_esr/rtl
mkdir -p sim programs/build build/test-logs

# (re)build the smoke program (same recipe as build.sh)
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/three_sipp_em_smoke.S -o programs/build/three_sipp_em_smoke.elf
"$OBJCOPY" -O binary -j .text programs/build/three_sipp_em_smoke.elf programs/build/three_sipp_em_smoke.bin
python3 shared/sw/bin2hex.py programs/build/three_sipp_em_smoke.bin programs/build/three_sipp_em_smoke.hex

echo "Building 3-SIPP-EM RVFI testbench (-DRISCV_FORMAL)..."
# three_sipp_esr_rvc is pulled in for the core's RVC fetch AND for the TB's independent
# instruction-at-pc reconstruction (check d).
build_sim sim/tb_three_sipp_em_rvfi \
  $VERILATOR -DRISCV_FORMAL -I"$G" -Irtl --top tb_three_sipp_em_rvfi --Mdir sim/v_tb_three_sipp_em_rvfi -o ../tb_three_sipp_em_rvfi \
  "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_regfile.sv" \
  "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
  "$G/three_sipp_esr_csr.sv" \
  rtl/three_sipp_fetch.sv rtl/three_sipp_div.sv rtl/three_sipp_alu.sv rtl/three_sipp_em_core.sv rtl/three_sipp_em_soc.sv tb/tb_three_sipp_em_rvfi.sv

NEGARG=""
if [ "${1:-}" = "neg" ]; then NEGARG="+NEG=1"; echo "Running NEGATIVE CONTROL (order-checker injection)..."
else echo "Running 3-SIPP-EM RVFI checker..."; fi
LOG=build/test-logs/rvfi.sim.log
run_sim "$LOG" sim/tb_three_sipp_em_rvfi +IMEM="$(pwd)/programs/build/three_sipp_em_smoke.hex" $NEGARG
# The negative control skips one rvfi_order tick, so checker (a) MUST fire and
# the testbench MUST print RVFI: FAIL; the positive run MUST print RVFI: PASS.
if [ -n "$NEGARG" ]; then expect_fail "$LOG" 'RVFI: FAIL'
else                     expect_pass "$LOG" 'RVFI: PASS'; fi
