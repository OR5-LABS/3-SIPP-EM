#!/usr/bin/env bash
# run_matmul.sh — build & run the Prajna MATRIX-TILE directed test.
# Computes a 4x4.4x4 int8->int32 matmul via POPA/ACCRD/ACCCLR and checks every
# int32 element against a Python golden baked into the program.
#   bash run_matmul.sh        # positive: expect "[TB] PASS"
#   bash run_matmul.sh neg    # negative control: expect "[TB] FAIL" (element 5 corrupted)
set -euo pipefail
cd "$(dirname "$0")"
. tests/verdict.sh
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
mkdir -p sim programs/build build/test-logs

NEGDEF=""
if [ "${1:-}" = "neg" ]; then NEGDEF="-DNEG"; echo "NEGATIVE CONTROL (element 5 golden corrupted -> expect a failing verdict)"; fi

# -x assembler-with-cpp so the .S runs through the C preprocessor (#ifdef NEG).
"$GCC" -x assembler-with-cpp $NEGDEF \
  -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/prajna_matmul.S -o programs/build/prajna_matmul.elf
"$OBJCOPY" -O binary -j .text programs/build/prajna_matmul.elf programs/build/prajna_matmul.bin
python shared/sw/bin2hex.py programs/build/prajna_matmul.bin programs/build/prajna_matmul.hex

echo "Building Prajna SoC (matrix-tile engine test)..."
# gandiva_rvc is required by prajna_core's RVC fetch path.
build_sim sim/tb_prajna_matmul \
  "$IVL" -g2012 -I "$G" -I rtl -o sim/tb_prajna_matmul \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  "$G/gandiva_csr.sv" \
  rtl/prajna_core.sv rtl/prajna_soc.sv tb/tb_prajna.sv

echo "Running Prajna matrix-tile directed test..."
LOG=build/test-logs/matmul.sim.log
run_sim "$LOG" "$VVP" sim/tb_prajna_matmul +IMEM="$(pwd)/programs/build/prajna_matmul.hex"
# The negative control deliberately corrupts golden element 5, so the testbench
# MUST report a failing verdict there; the positive run MUST report [TB] PASS.
if [ -n "$NEGDEF" ]; then expect_fail "$LOG" '\[TB\] FAIL'
else                      expect_pass "$LOG" '\[TB\] PASS'; fi
