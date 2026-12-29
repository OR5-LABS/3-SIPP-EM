#!/usr/bin/env bash
# run_directed.sh — directed tests for bugs found by random co-simulation (sw/directed/*.S).
# Each program stores 1 to tohost on success; every one must report [TB] PASS.
set -euo pipefail
cd "$(dirname "$0")"
. tests/verdict.sh
if [[ "$(type -t find_gcc)" != function ]]; then
  find_gcc() { local p; for p in "${RISCV_TC:+$RISCV_TC/}riscv-none-elf" riscv-none-elf riscv64-unknown-elf; do
    command -v "$p-gcc" >/dev/null 2>&1 && { echo "$p"; return 0; }; done; echo "no RISC-V GCC (set RISCV_TC)" >&2; return 1; }
fi
TCP=$(find_gcc); G=shared/three_sipp_esr/rtl
VERILATOR="${VERILATOR:-verilator --binary --timing --timescale 1ns/1ps -Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN -Wno-TIMESCALEMOD -Wno-PINMISSING -Wno-UNSIGNED}"
mkdir -p sim programs/build
$VERILATOR -I"$G" -Irtl --top tb_three_sipp_em --Mdir sim/v_directed -o ../tb_directed \
  "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_regfile.sv" "$G/three_sipp_esr_immgen.sv" \
  "$G/three_sipp_esr_rvc.sv" "$G/three_sipp_esr_csr.sv" rtl/three_sipp_fetch.sv rtl/three_sipp_div.sv rtl/three_sipp_alu.sv \
  rtl/three_sipp_em_core.sv rtl/three_sipp_em_soc.sv tb/tb_three_sipp_em.sv > sim/build_directed.log 2>&1 \
  || { tail -20 sim/build_directed.log; echo "directed: build FAILED"; exit 1; }
bad=0
for t in mepc_bit0 minstret_write csr_illegal undef_base undef_custom hpm_events \
         amo_misaligned csr_warl csr_unknown mcycle_write undef_system undef_rvc; do
  march=rv32im_zicsr; case $t in amo_misaligned|csr_warl|csr_unknown|mcycle_write|undef_rvc) march=rv32imac_zicsr;; esac
  b=programs/build/dir_$t
  "$TCP-gcc" -march=$march -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax -T shared/sw/link.ld sw/directed/$t.S -o $b.elf
  "$TCP-objcopy" -O binary -j .text $b.elf $b.bin
  python3 shared/sw/bin2hex.py $b.bin $b.hex > /dev/null
  # through a file: "sim | grep -q" would kill the simulator early and fail under pipefail
  ./sim/tb_directed +IMEM="$PWD/$b.hex" +MAXCYC=100000 > sim/dir_$t.log 2>&1 || true
  if grep -q '^\[TB\] PASS$' sim/dir_$t.log; then echo "directed $t: PASS"; else echo "directed $t: FAIL"; bad=1; fi
done
# halt/resume at random moments (debug build)
$VERILATOR -DRISCV_DEBUG -I"$G" -Irtl --top tb_three_sipp_em_halt --Mdir sim/v_halt -o ../tb_halt \
  "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_regfile.sv" "$G/three_sipp_esr_immgen.sv" \
  "$G/three_sipp_esr_rvc.sv" "$G/three_sipp_esr_csr.sv" rtl/three_sipp_fetch.sv rtl/three_sipp_div.sv rtl/three_sipp_alu.sv \
  rtl/three_sipp_em_core.sv tb/tb_three_sipp_em_halt.sv > sim/build_halt.log 2>&1 || { tail -20 sim/build_halt.log; echo "halt: build FAILED"; exit 1; }
b=programs/build/halt_stress
"$TCP-gcc" -march=rv32ima_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax -T shared/sw/link.ld sw/directed/halt_stress.S -o $b.elf
"$TCP-objcopy" -O binary -j .text $b.elf $b.bin; python3 shared/sw/bin2hex.py $b.bin $b.hex > /dev/null
r=$(./sim/tb_halt +IMEM="$PWD/$b.hex" 2>&1 | grep '^HALT:' || true); echo "directed halt_stress: ${r#HALT: }"
[[ "$r" == "HALT: PASS"* ]] || bad=1
exit $bad
