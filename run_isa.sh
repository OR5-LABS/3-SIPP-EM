#!/usr/bin/env bash
# run_isa.sh — build & run the OFFICIAL riscv-tests ISA suites on Prajna.
#
# Suites: rv32ui (base integer), rv32um (M), rv32ua (A), rv32uc (C), rv32mi
# (machine-mode / Zicsr) and "local" (this repo's directed tests in tests/isa,
# written against the same environment for decode behavior the official sources
# do not reach on this core).  The test sources under third_party/compliance/
# riscv-tests are the unmodified upstream ones; only the environment is
# adapted (third_party/compliance/env_p: image linked at 0x8000_0000, result
# written to the tohost register at 0x2000_0000, M-mode only — see the header
# of env_p/riscv_test.h).  They run on tb/tb_prajna_isa.sv, which wraps the
# unmodified rtl/prajna_core.sv in a unified 64 KB RAM, because the riscv-tests
# images mix code and data in one region while prajna_soc has split IMEM/DRAM.
#
# A test that cannot run on this core is listed in SKIP below with the reason
# and reported as SKIP — never silently dropped.
#
#   ./run_isa.sh                 # all suites
#   ./run_isa.sh rv32ui rv32um   # selected suites
#
# Prints per-test PASS/FAIL/SKIP and a total; exits non-zero if any test fails
# to build, does not report PASS, or if the negative control stops working.
set -uo pipefail
cd "$(dirname "$0")"
. tests/verdict.sh
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
CMP=third_party/compliance; ENV=$CMP/env_p
SUITES="${*:-rv32ui rv32um rv32ua rv32uc rv32mi local}"
OUT=build/isa
mkdir -p "$OUT" sim build/test-logs

# suite/test -> the reason it cannot run on Prajna (reported as SKIP).
declare -A SKIP=(
  [rv32mi/breakpoint]="needs the Sdtrig trigger CSRs (tselect/tdata1/tdata2); Prajna's debug module has no hardware triggers"
  [rv32mi/pmpaddr]="needs PMP; prajna_core instantiates gandiva_csr with PMP_REGIONS=0 (no physical memory protection)"
  [rv32mi/csr]="needs User mode (mstatus.MPP=U, mret to U, U-mode CSR access traps); Prajna is machine-mode only"
  [rv32mi/zicntr]="needs the Zicntr user counters cycle/time/instret (0xC00-0xC02); Prajna implements only the machine-mode mcycle/minstret"
  [rv32mi/instret_overflow]="writes minstret and requires the exact architectural retire count; gandiva_csr's minstret is not software-writable"
)

echo "== Compiling tb_prajna_isa =="
build_sim sim/tb_prajna_isa \
  "$IVL" -g2012 -I "$G" -I rtl -o sim/tb_prajna_isa \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_regfile.sv" \
  "$G/gandiva_muldiv.sv" "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  "$G/gandiva_csr.sv" \
  rtl/prajna_core.sv tb/tb_prajna_isa.sv || exit 1

# build_one <suite> <source.S> <out-basename> -> 0 on success
build_one() {
  local d="$1" src="$2" o="$3" march
  case "$d" in
    rv32uc) march=rv32imac_zicsr_zifencei ;;
    rv32ua) march=rv32ima_zicsr_zifencei  ;;
    *)      march=rv32im_zicsr_zifencei   ;;
  esac
  "$GCC" -march=$march -mabi=ilp32 -static -fno-pic -nostdlib -nostartfiles \
    -Wl,--no-relax -I "$ENV" -I "$CMP/riscv-tests/isa/macros/scalar" \
    -T "$ENV/link.ld" "$src" -o "$OUT/$o.elf" 2>"$OUT/$o.cc.log" || return 1
  "$OBJCOPY" -O binary "$OUT/$o.elf" "$OUT/$o.bin"
  python3 shared/sw/bin2hex.py "$OUT/$o.bin" "$OUT/$o.hex" >/dev/null
}

pass=0; fail=0; skip=0; failed=""
for d in $SUITES; do
  # "local" is this repo's own directed tests, written against the same env.
  case "$d" in local) SRCDIR=tests/isa ;; *) SRCDIR=$CMP/riscv-tests/isa/$d ;; esac
  for src in "$SRCDIR"/*.S; do
    [ -f "$src" ] || continue
    t=$(basename "$src" .S)
    if [ -n "${SKIP[$d/$t]+x}" ]; then
      printf "  %-22s SKIP (%s)\n" "$d/$t" "${SKIP[$d/$t]}"; skip=$((skip+1)); continue
    fi
    if ! build_one "$d" "$src" "$d-$t"; then
      printf "  %-22s FAIL [build error, see %s]\n" "$d/$t" "$OUT/$d-$t.cc.log"
      fail=$((fail+1)); failed="$failed $d/$t"; continue
    fi
    res=$("$VVP" sim/tb_prajna_isa +HEX="$OUT/$d-$t.hex" 2>&1); vrc=$?
    echo "$res" > "$OUT/$d-$t.sim.log"
    if [ "$vrc" -eq 0 ] && echo "$res" | grep -q "^ISA: PASS$"; then
      printf "  %-22s PASS\n" "$d/$t"; pass=$((pass+1))
    else
      why=$(echo "$res" | grep -aE "^ISA: (FAIL|TIMEOUT)" | head -1)
      printf "  %-22s FAIL [%s; vvp exit %s]\n" "$d/$t" "${why:-no ISA verdict}" "$vrc"
      fail=$((fail+1)); failed="$failed $d/$t"
    fi
  done
done
echo "==== ISA: $pass passed, $fail failed, $skip skipped of $((pass+fail+skip)) (p env) ===="

# ---------------------------------------------------------------------------
# Negative control: corrupt test 2's expected sum in rv32ui/add. The core must
# then report test 2 failing (tohost = (2<<1)|1 = 5). This proves the harness
# really executes the test bodies — a broken environment that fell straight
# through to RVTEST_PASS would be caught here.
# ---------------------------------------------------------------------------
# rv32ui/add.S is a thin wrapper that #includes ../rv64ui/add.S, so the
# corruption goes into a patched copy of the rv64 body next to a copy of the
# wrapper, keeping the relative include intact.
neg_ok=0
rm -rf "$OUT/neg"; mkdir -p "$OUT/neg/rv32ui" "$OUT/neg/rv64ui"
cp "$CMP/riscv-tests/isa/rv32ui/add.S" "$OUT/neg/rv32ui/add.S"
sed 's/TEST_RR_OP( 2,  add, 0x00000000, 0x00000000, 0x00000000 )/TEST_RR_OP( 2,  add, 0x00000001, 0x00000000, 0x00000000 )/' \
  "$CMP/riscv-tests/isa/rv64ui/add.S" > "$OUT/neg/rv64ui/add.S"
if cmp -s "$OUT/neg/rv64ui/add.S" "$CMP/riscv-tests/isa/rv64ui/add.S"; then
  echo "negative control BROKEN: the corruption patch no longer applies to rv64ui/add.S"
  failed="$failed negative-control"
elif build_one rv32ui "$OUT/neg/rv32ui/add.S" neg_add; then
  "$VVP" sim/tb_prajna_isa +HEX="$OUT/neg_add.hex" > "$OUT/neg_add.sim.log" 2>&1
  grep -q "^ISA: FAIL (testnum 2)$" "$OUT/neg_add.sim.log" && neg_ok=1
fi
if [ $neg_ok = 1 ]; then
  echo "negative control (corrupted rv32ui/add test 2): correctly reported testnum 2"
else
  echo "negative control BROKEN: corrupted rv32ui/add was not reported as test 2 failing"
  failed="$failed negative-control"
fi

if [ -n "$failed" ]; then echo "FAILED:$failed"; exit 1; fi
[ "$pass" -gt 0 ] || { echo "no tests ran"; exit 1; }
exit 0
