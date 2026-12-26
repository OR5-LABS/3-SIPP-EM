#!/usr/bin/env bash
# run_debug.sh — build & run the 3-SIPP-EM RISC-V Debug-Module testbench under
# Verilator. Compiles three_sipp_em_core with -DRISCV_DEBUG so its in-core Debug Module
# (DMI register bus + Access-Register abstract commands) exists, then exercises
# halt -> abstract GPR read -> abstract GPR write -> resume against a small
# counter+store program.
#   bash run_debug.sh        # positive: expect "DEBUG: PASS"
#   bash run_debug.sh neg    # negative control: expect "DEBUG: FAIL"
set -euo pipefail
cd "$(dirname "$0")"
. tests/verdict.sh

G=shared/three_sipp_esr/rtl
mkdir -p sim build/test-logs

echo "Building 3-SIPP-EM DEBUG testbench (-DRISCV_DEBUG)..."
build_sim sim/tb_three_sipp_em_debug \
  $VERILATOR -DRISCV_DEBUG -I"$G" -Irtl --top tb_three_sipp_em_debug --Mdir sim/v_tb_three_sipp_em_debug -o ../tb_three_sipp_em_debug \
  "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_regfile.sv" \
  "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
  "$G/three_sipp_esr_csr.sv" \
  rtl/three_sipp_fetch.sv rtl/three_sipp_div.sv rtl/three_sipp_alu.sv rtl/three_sipp_em_core.sv tb/tb_three_sipp_em_debug.sv

NEGARG=""
if [ "${1:-}" = "neg" ]; then NEGARG="+NEG=1"; echo "Running NEGATIVE CONTROL (abstract GPR write skipped)..."
else echo "Running 3-SIPP-EM Debug-Module checker..."; fi
LOG=build/test-logs/debug.sim.log
run_sim "$LOG" sim/tb_three_sipp_em_debug $NEGARG
# The negative control skips the abstract GPR write, so the post-resume store
# check MUST fire; the positive run MUST print DEBUG: PASS.
if [ -n "$NEGARG" ]; then expect_fail "$LOG" 'DEBUG: FAIL'
else                     expect_pass "$LOG" 'DEBUG: PASS'; fi
