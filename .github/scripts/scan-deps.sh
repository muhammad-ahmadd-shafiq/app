#!/usr/bin/env bash
# Dependency policy check. A look-alike of a popular package name is a hard blocker.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
START=$(date +%s)

if python3 "$HERE/dep_policy.py" \
     --allow .github/policy/allowed-deps.txt \
     --popular .github/policy/popular-packages.txt \
     --out dep-policy-details.json; then
  COUNT=$(jq '.items | length' dep-policy-details.json)
  if [ "$COUNT" -gt 0 ]; then STATUS=fail; else STATUS=pass; fi
else
  echo "dep-policy errored, failing closed"
  echo '{"items": []}' > dep-policy-details.json
  COUNT=0
  STATUS=fail
fi

jq -r '.items[] | "TYPOSQUAT: \(.package) resembles \(.resembles) (\(.file))"' dep-policy-details.json

STAGE=dep-policy TOOL=dep-policy STATUS=$STATUS CRITICAL=$COUNT \
  DURATION=$(( $(date +%s) - START )) DETAILS_FILE=dep-policy-details.json \
  bash "$HERE/report.sh"