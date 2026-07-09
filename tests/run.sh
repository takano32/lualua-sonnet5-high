#!/usr/bin/env bash
# Runs every tests/cases/*.lua through lualua and through the host Lua
# interpreter, and diffs the output. Since the host is a real Lua runtime,
# it doubles as the oracle for expected behavior -- no hand-maintained
# fixture files needed.
set -u
cd "$(dirname "$0")/.."

PASS=0
FAIL=0

for f in tests/cases/*.lua; do
  name=$(basename "$f")
  expected=$(lua "$f" 2>&1)
  actual=$(lua main.lua "$f" 2>&1)
  if [ "$expected" == "$actual" ]; then
    echo "ok   $name"
    PASS=$((PASS+1))
  else
    echo "FAIL $name"
    diff <(echo "$expected") <(echo "$actual") | sed 's/^/    /'
    FAIL=$((FAIL+1))
  fi
done

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
