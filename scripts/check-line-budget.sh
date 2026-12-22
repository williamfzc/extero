#!/usr/bin/env bash
# Enforce <= 300 lines per production Swift file under Sources/.
set -euo pipefail

MAX_LINES=300
FAILED=0

while IFS= read -r file; do
  lines=$(wc -l < "$file" | tr -d ' ')
  if [ "$lines" -gt "$MAX_LINES" ]; then
    echo "line-budget: FAIL $file ($lines > $MAX_LINES)" >&2
    FAILED=1
  fi
done < <(find Sources -name '*.swift' | sort)

if [ "$FAILED" -ne 0 ]; then
  exit 1
fi
echo "line-budget: OK (all production Swift files <= $MAX_LINES lines)"
