#!/usr/bin/env bash
# run_debug.sh — build & run the Prajna RISC-V Debug-Module testbench under
# Icarus. Compiles prajna_core with -DRISCV_DEBUG so its in-core Debug Module
# (DMI register bus + Access-Register abstract commands) exists, then exercises
# halt -> abstract GPR read -> abstract GPR write -> resume against a small
# counter+store program.
#   bash run_debug.sh        # positive: expect "DEBUG: PASS"
#   bash run_debug.sh neg    # negative control: expect "DEBUG: FAIL"
set -euo pipefail
cd "$(dirname "$0")"
. tests/verdict.sh
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
mkdir -p sim build/test-logs

echo "Building Prajna DEBUG testbench (-DRISCV_DEBUG)..."
build_sim sim/tb_prajna_debug \
  "$IVL" -g2012 -DRISCV_DEBUG -I "$G" -I rtl -o sim/tb_prajna_debug \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  "$G/gandiva_csr.sv" \
  rtl/prajna_core.sv tb/tb_prajna_debug.sv

NEGARG=""
if [ "${1:-}" = "neg" ]; then NEGARG="+NEG=1"; echo "Running NEGATIVE CONTROL (abstract GPR write skipped)..."
else echo "Running Prajna Debug-Module checker..."; fi
LOG=build/test-logs/debug.sim.log
run_sim "$LOG" "$VVP" sim/tb_prajna_debug $NEGARG
# The negative control skips the abstract GPR write, so the post-resume store
# check MUST fire; the positive run MUST print DEBUG: PASS.
if [ -n "$NEGARG" ]; then expect_fail "$LOG" 'DEBUG: FAIL'
else                     expect_pass "$LOG" 'DEBUG: PASS'; fi
