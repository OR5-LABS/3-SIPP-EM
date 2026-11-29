#!/usr/bin/env bash
# formal/run_formal.sh — Run SymbiYosys BMC / Verilator formal elaboration check
set -euo pipefail
cd "$(dirname "$0")/.."

if command -v sby &>/dev/null; then
  echo "Running SymbiYosys bounded model check..."
  sby -f formal/three_sipp_em.sby
else
  echo "sby not on PATH; running Verilator --lint-only formal SVA elaboration check..."
  G=shared/three_sipp_esr/rtl
  verilator --lint-only -Wall -DFORMAL -DRISCV_FORMAL \
    -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINMISSING -Wno-TIMESCALEMOD -Wno-UNDRIVEN -Wno-PINCONNECTEMPTY -Wno-CASEINCOMPLETE -Wno-BLKSEQ -Wno-DECLFILENAME -Wno-MULTIDRIVEN \
    -I$G -Irtl \
    $G/three_sipp_esr_pkg.sv \
    $G/three_sipp_esr_alu.sv \
    $G/three_sipp_esr_regfile.sv \
    $G/three_sipp_esr_muldiv.sv \
    $G/three_sipp_esr_csr.sv \
    $G/three_sipp_esr_immgen.sv \
    rtl/three_sipp_em_core.sv \
    formal/three_sipp_em_formal.sv --top-module three_sipp_em_formal
  echo "FORMAL ELABORATION: PASS (install sby + z3 to execute full BMC depth=25)"
fi
