#!/usr/bin/env bash
# run_rvfi.sh — build & run the Prajna RVFI self-checking testbench under Icarus.
# Compiles prajna_core with -DRISCV_FORMAL so its RVFI retirement port exists,
# then runs the real prajna_smoke program and asserts the RVFI invariants.
#   bash run_rvfi.sh        # positive: expect "RVFI: PASS"
#   bash run_rvfi.sh neg    # negative control: expect "RVFI: FAIL"
set -euo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
mkdir -p sim programs/build

# (re)build the smoke program (same recipe as build.sh)
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/prajna_smoke.S -o programs/build/prajna_smoke.elf
"$OBJCOPY" -O binary -j .text programs/build/prajna_smoke.elf programs/build/prajna_smoke.bin
python shared/sw/bin2hex.py programs/build/prajna_smoke.bin programs/build/prajna_smoke.hex

echo "Building Prajna RVFI testbench (-DRISCV_FORMAL)..."
# gandiva_rvc is pulled in for the core's RVC fetch AND for the TB's independent
# instruction-at-pc reconstruction (check d).
"$IVL" -g2012 -DRISCV_FORMAL -I "$G" -I rtl -o sim/tb_prajna_rvfi \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  rtl/prajna_core.sv rtl/prajna_soc.sv tb/tb_prajna_rvfi.sv \
  2>&1 | grep -viE "sorry|warning" || true

NEGARG=""
if [ "${1:-}" = "neg" ]; then NEGARG="+NEG=1"; echo "Running NEGATIVE CONTROL (expect RVFI: FAIL)..."
else echo "Running Prajna RVFI checker..."; fi
"$VVP" sim/tb_prajna_rvfi +IMEM="$(pwd)/programs/build/prajna_smoke.hex" $NEGARG
