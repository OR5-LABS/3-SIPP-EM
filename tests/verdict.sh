#!/usr/bin/env bash
# tests/verdict.sh — shared build/verdict helpers for the Prajna test scripts.
# Sourced (not executed) by build.sh, run_debug.sh, run_matmul.sh, run_rvfi.sh
# and run_isa.sh.
#
# Every Prajna testbench ends with $finish, so vvp exits 0 even when its own
# checker printed FAIL. Without these helpers a broken core still gives a green
# script. Each helper turns the *printed verdict* into the script's exit code:
#
#   build_sim  <outfile> <iverilog ...>  compile; fail if <outfile> is missing
#   run_sim    <logfile> <command ...>   run; tee to <logfile>; fail if the
#                                        simulator itself exits non-zero
#   expect_pass <logfile> <regex>        the log must match <regex> and must NOT
#                                        contain FAIL / TIMEOUT / MISMATCH /
#                                        ERROR / FATAL anywhere
#   expect_fail <logfile> <regex>        negative control: the log MUST match
#                                        <regex> (the designed failure verdict);
#                                        an unexpected PASS is an error
#
# Failure keywords searched for by expect_pass. 'FAIL=0x' is excluded because a
# register dump may legitimately print it (same exclusion as run_tests.sh).
VERDICT_BAD_RE='\b(FAIL|FAILED|FAILURE|TIMEOUT|MISMATCH|ERROR|FATAL)\b'

build_sim() {
  local out="$1"; shift
  rm -f "$out"
  "$@" 2>&1 | grep -viE "sorry|warning" || true
  if [ ! -s "$out" ]; then
    echo "VERDICT-ERROR: compile produced no $out"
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
