#!/bin/bash
# Run SaintOS's test suites:   aerynos/tests/run.sh [SUITE...]   (default: all of them)
# Each suite tests ../rootfs from a scratch folder (/tmp/saintos-tests) with fake hardware and stand-in commands.
# Needs bash, python3 and curl; gcc for the Divine suites; sudo for divine-helper (skipped without them).
cd "$(dirname "$0")" || exit 1
suites=("$@")
[ ${#suites[@]} -gt 0 ] || suites=($(ls ./*.sh | grep -vE '/(lib|run)\.sh$' | sed 's|^\./||; s|\.sh$||'))
failed=() start=$(date +%s)
for s in "${suites[@]}"; do
    echo "=== $s"
    if ! bash "./$s.sh" 2>&1 | tee "/tmp/saintos-tests-$s.log" | grep -E '^(FAIL|SKIP)|: [0-9]+ passed|timed out'; then :; fi
    grep -qE "^$s: [0-9]+ passed, 0 failed|^$s: skipped" "/tmp/saintos-tests-$s.log" || failed+=("$s")
done
echo
echo "${#suites[@]} suites in $(( $(date +%s) - start ))s; failed: ${failed[*]:-none}   (logs: /tmp/saintos-tests-SUITE.log)"
[ ${#failed[@]} -eq 0 ]
