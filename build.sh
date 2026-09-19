#!/usr/bin/env bash
# Build & run the Prajna AI/ML (RV32IM + prajna_mac) smoke under Icarus Verilog.
set -euo pipefail
cd "$(dirname "$0")"
. tests/verdict.sh
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
mkdir -p sim programs/build build/test-logs

# compile the smoke (.text.init at IMEM 0 via the shared link.ld)
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/prajna_smoke.S -o programs/build/prajna_smoke.elf
"$OBJCOPY" -O binary -j .text programs/build/prajna_smoke.elf programs/build/prajna_smoke.bin
python shared/sw/bin2hex.py programs/build/prajna_smoke.bin programs/build/prajna_smoke.hex

echo "Building Prajna SoC (DISTINCT prajna_core RV32IM + in-pipeline dot-product MAC)..."
# Prajna has its OWN pipeline (rtl/prajna_core.sv); it reuses ONLY the shared
# stateless leaf cells (pkg/alu/muldiv/immgen/regfile) — not gandiva_core.
build_sim sim/tb_prajna \
  "$IVL" -g2012 -I "$G" -I rtl -o sim/tb_prajna \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  "$G/gandiva_csr.sv" \
  rtl/prajna_core.sv rtl/prajna_soc.sv tb/tb_prajna.sv

echo "Running Prajna AI/ML smoke..."
LOG=build/test-logs/build.sim.log
run_sim "$LOG" "$VVP" sim/tb_prajna +IMEM="$(pwd)/programs/build/prajna_smoke.hex"
expect_pass "$LOG" '\[TB\] PASS'
