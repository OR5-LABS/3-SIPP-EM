#!/usr/bin/env bash
# run_negative.sh — run every deliberate negative control and check that each
# one still behaves as designed.
#
# run_debug.sh, run_matmul.sh and run_rvfi.sh each take a "neg" argument that
# injects a known defect (skipped abstract GPR write / corrupted golden element
# / skipped rvfi_order tick). A negative control is only worth anything if it is
# actually run, so this script runs all three and requires that each:
#   * exits 0            — the control failed the way it is designed to, and
#   * printed the designed failure verdict in its simulation log.
# If a negative control silently starts PASSING (a checker stopped being
# load-bearing), this script exits non-zero.
set -uo pipefail
cd "$(dirname "$0")"
mkdir -p build/test-logs

fails=0
check() {  # check <script> <expected failure verdict regex>
  local s="$1" want="$2" log="build/test-logs/neg-${1%.sh}.log" rc
  bash "$s" neg > "$log" 2>&1; rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "NEGATIVE $s : BROKEN (script exited $rc; the control should still exit 0)"
    tail -n 5 "$log"; fails=$((fails+1)); return
  fi
  if ! grep -qaE "$want" "$log"; then
    echo "NEGATIVE $s : BROKEN (no '$want' in $log — the injected defect was not detected)"
    tail -n 5 "$log"; fails=$((fails+1)); return
  fi
  echo "NEGATIVE $s : ok (injected defect detected: '$want')"
}

check run_debug.sh  'DEBUG: FAIL'
check run_matmul.sh '\[TB\] FAIL'
check run_rvfi.sh   'RVFI: FAIL'

if [ "$fails" -eq 0 ]; then
  echo "NEGATIVE CONTROLS: PASS (3/3 injected defects detected)"
  exit 0
fi
echo "NEGATIVE CONTROLS: $fails broken"
exit 1
