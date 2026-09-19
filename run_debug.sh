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
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
mkdir -p sim

echo "Building Prajna DEBUG testbench (-DRISCV_DEBUG)..."
"$IVL" -g2012 -DRISCV_DEBUG -I "$G" -I rtl -o sim/tb_prajna_debug \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  rtl/prajna_core.sv tb/tb_prajna_debug.sv \
  2>&1 | grep -viE "sorry|warning" || true

NEGARG=""
if [ "${1:-}" = "neg" ]; then NEGARG="+NEG=1"; echo "Running NEGATIVE CONTROL (expect DEBUG: FAIL)..."
else echo "Running Prajna Debug-Module checker (expect DEBUG: PASS)..."; fi
"$VVP" sim/tb_prajna_debug $NEGARG
