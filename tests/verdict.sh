#!/usr/bin/env bash
# tests/verdict.sh — shared build/verdict helpers for the 3-SIPP-EM test scripts.
# Sourced (not executed) by build.sh, run_debug.sh, run_matmul.sh,
# run_rvfi.sh and run_directed.sh.

# Standard toolchain paths
if [[ -d "/opt/riscv/bin" && ":$PATH:" != *":/opt/riscv/bin:"* ]]; then
  export PATH="/opt/riscv/bin:$PATH"
fi

find_gcc() {
  local pfx
  for pfx in "${RISCV_TC:+$RISCV_TC/}riscv-none-elf" riscv-none-elf riscv64-unknown-elf riscv32-unknown-elf; do
    if command -v "$pfx-gcc" > /dev/null 2>&1; then echo "$pfx"; return 0; fi
  done
  echo "ERROR: no RISC-V GCC found (set RISCV_TC)" >&2; return 1
}

VERILATOR="${VERILATOR:-verilator --binary --timing -Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN -Wno-TIMESCALEMOD -Wno-PINMISSING -Wno-UNOPTFLAT -j 4}"

# Failure keywords searched for by expect_pass. 'FAIL=0x' is excluded because a
# register dump may legitimately print it (same exclusion as run_tests.sh).
VERDICT_BAD_RE='\b(FAIL|FAILED|FAILURE|TIMEOUT|MISMATCH|ERROR|FATAL)\b'

build_sim() {
  local out="$1"; shift
  rm -f "$out"
  local rc=0
  "$@" 2>&1 | grep -viE "sorry|warning" || rc=$?
  if [ ! -s "$out" ]; then
    echo "VERDICT-ERROR: compile produced no $out (exit $rc)"
    return 1
  fi
  return 0
}

run_sim() {
  local log="$1"; shift
  mkdir -p "$(dirname "$log")"
  "$@" 2>&1 | tee "$log"
  local rc=${PIPESTATUS[0]}
  if [ "$rc" -ne 0 ]; then
    echo "VERDICT-ERROR: simulator exited $rc"
    return 1
  fi
  return 0
}

expect_pass() {
  local log="$1" want="$2" rc=0
  if ! grep -qaE "$want" "$log"; then
    echo "VERDICT-ERROR: no '$want' verdict line in $log"
    rc=1
  fi
  if grep -aE "$VERDICT_BAD_RE" "$log" | grep -avE 'FAIL=0x' | grep -q .; then
    echo "VERDICT-ERROR: failure keyword in $log:"
    grep -aE "$VERDICT_BAD_RE" "$log" | grep -avE 'FAIL=0x' | head -5
    rc=1
  fi
  [ "$rc" = 0 ] && echo "VERDICT: ok (matched '$want', no failure keywords)"
  return $rc
}

expect_fail() {
  local log="$1" want="$2"
  if ! grep -qaE "$want" "$log"; then
    echo "VERDICT-ERROR: negative control did not produce '$want' in $log"
    return 1
  fi
  echo "VERDICT: ok (negative control produced the designed '$want')"
  return 0
}

check_run() {
  local name="$1" pat="$2" rc=0; shift 2
  mkdir -p "build/test-logs"
  "$@" 2>&1 | tee "build/test-logs/$name.sim.log" || rc=$?
  if [[ $rc -ne 0 ]]; then echo "$name: FAILED (exit $rc)"; return 1; fi
  if grep -aqE '\bFAIL|TIMEOUT|MISMATCH|%Error' "build/test-logs/$name.sim.log"; then
    echo "$name: FAILED (failure reported)"; return 1
  fi
  if ! grep -aqE "$pat" "build/test-logs/$name.sim.log"; then
    echo "$name: FAILED (no PASS verdict)"; return 1
  fi
  echo "VERDICT: ok ($name matched '$pat')"
  return 0
}
