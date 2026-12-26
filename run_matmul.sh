#!/usr/bin/env bash
# run_matmul.sh — build & run the 3-SIPP-EM MATRIX-TILE directed test.
# Computes a 4x4.4x4 int8->int32 matmul via POPA/ACCRD/ACCCLR and checks every
# int32 element against a Python golden baked into the program.
#   bash run_matmul.sh        # positive: expect "[TB] PASS"
#   bash run_matmul.sh neg    # negative control: expect "[TB] FAIL" (element 5 corrupted)
set -euo pipefail
cd "$(dirname "$0")"
. tests/verdict.sh

TCP=$(find_gcc)
GCC="$TCP-gcc"; OBJCOPY="$TCP-objcopy"
G=shared/three_sipp_esr/rtl
mkdir -p sim programs/build build/test-logs

NEGDEF=""
if [ "${1:-}" = "neg" ]; then NEGDEF="-DNEG"; echo "NEGATIVE CONTROL (element 5 golden corrupted -> expect a failing verdict)"; fi

# -x assembler-with-cpp so the .S runs through the C preprocessor (#ifdef NEG).
"$GCC" -x assembler-with-cpp $NEGDEF \
  -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/three_sipp_em_matmul.S -o programs/build/three_sipp_em_matmul.elf
"$OBJCOPY" -O binary -j .text programs/build/three_sipp_em_matmul.elf programs/build/three_sipp_em_matmul.bin
python3 shared/sw/bin2hex.py programs/build/three_sipp_em_matmul.bin programs/build/three_sipp_em_matmul.hex

echo "Building 3-SIPP-EM SoC (matrix-tile engine test)..."
# three_sipp_esr_rvc is required by three_sipp_em_core's RVC fetch path.
build_sim sim/tb_three_sipp_em_matmul \
  $VERILATOR -I"$G" -Irtl --top tb_three_sipp_em --Mdir sim/v_tb_three_sipp_em_matmul -o ../tb_three_sipp_em_matmul \
  "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_regfile.sv" \
  "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
  "$G/three_sipp_esr_csr.sv" \
  rtl/three_sipp_fetch.sv rtl/three_sipp_div.sv rtl/three_sipp_alu.sv rtl/three_sipp_em_core.sv rtl/three_sipp_em_soc.sv tb/tb_three_sipp_em.sv

echo "Running 3-SIPP-EM matrix-tile directed test..."
LOG=build/test-logs/matmul.sim.log
run_sim "$LOG" sim/tb_three_sipp_em_matmul +IMEM="$(pwd)/programs/build/three_sipp_em_matmul.hex"
# The negative control deliberately corrupts golden element 5, so the testbench
# MUST report a failing verdict there; the positive run MUST report [TB] PASS.
if [ -n "$NEGDEF" ]; then expect_fail "$LOG" '\[TB\] FAIL'
else                      expect_pass "$LOG" '\[TB\] PASS'; fi
