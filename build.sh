#!/usr/bin/env bash
# Build & run the 3-SIPP-EM AI/ML (RV32IM + three_sipp_em_mac) smoke under Verilator.
#   ./build.sh [sim|arch|arch-sim]
#     arch-sim  build the architectural-test simulator only
#     arch      build it and run the official RISC-V Architecture Test suite
set -euo pipefail
cd "$(dirname "$0")"
. tests/verdict.sh

TCP=$(find_gcc)
GCC="$TCP-gcc"; OBJCOPY="$TCP-objcopy"
G=shared/three_sipp_esr/rtl
ACTION="${1:-sim}"

if [[ "$ACTION" == "arch-sim" || "$ACTION" == "arch" ]]; then
  mkdir -p sim build/test-logs
  echo "Building 3-SIPP-EM architectural-test simulator (Verilator)..."
  build_sim sim/tb_three_sipp_em_arch \
    $VERILATOR -I"$G" -Irtl --top tb_three_sipp_em_arch --Mdir sim/v_tb_three_sipp_em_arch -o ../tb_three_sipp_em_arch \
    "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_regfile.sv" \
    "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
    "$G/three_sipp_esr_csr.sv" \
    rtl/three_sipp_em_core.sv tb/tb_three_sipp_em_arch.sv
  if [[ "$ACTION" == "arch" ]]; then
    echo "Running RISC-V Architectural Compliance Test suite..."
    exec python3 arch-test/run_arch_test.py
  fi
  exit 0
fi

mkdir -p sim programs/build build/test-logs

# compile the smoke (.text.init at IMEM 0 via the shared link.ld)
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/three_sipp_em_smoke.S -o programs/build/three_sipp_em_smoke.elf
"$OBJCOPY" -O binary -j .text programs/build/three_sipp_em_smoke.elf programs/build/three_sipp_em_smoke.bin
python3 shared/sw/bin2hex.py programs/build/three_sipp_em_smoke.bin programs/build/three_sipp_em_smoke.hex

echo "Building 3-SIPP-EM SoC (DISTINCT three_sipp_em_core RV32IM + in-pipeline dot-product MAC)..."
# 3-SIPP-EM has its OWN pipeline (rtl/three_sipp_em_core.sv); it reuses ONLY the shared
# stateless leaf cells (pkg/alu/muldiv/immgen/regfile) — not three_sipp_esr_core.
build_sim sim/tb_three_sipp_em \
  $VERILATOR -I"$G" -Irtl --top tb_three_sipp_em --Mdir sim/v_tb_three_sipp_em -o ../tb_three_sipp_em \
  "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_regfile.sv" \
  "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
  "$G/three_sipp_esr_csr.sv" \
  rtl/three_sipp_em_core.sv rtl/three_sipp_em_soc.sv tb/tb_three_sipp_em.sv

echo "Running 3-SIPP-EM AI/ML smoke..."
LOG=build/test-logs/build.sim.log
run_sim "$LOG" sim/tb_three_sipp_em +IMEM="$(pwd)/programs/build/three_sipp_em_smoke.hex"
expect_pass "$LOG" '\[TB\] PASS'
