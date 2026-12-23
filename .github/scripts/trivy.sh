#!/usr/bin/env bash
# Vulnerability scan with Trivy.
# Usage: trivy.sh <fs|image> <target> <stage-name>
# CRITICAL fails the gate, HIGH gives a warn.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="$1"; TARGET="$2"; STAGE_NAME="$3"
START=$(date +%s)
OUT="trivy-${STAGE_NAME}.json"

# Vulnerability DB: refresh at most every 12 hours, retry the download, and fall
# back to the cached copy if the download fails. A flaky download must not look
# like a failed scan.
CACHE="${TRIVY_CACHE_DIR:-$HOME/.cache/trivy}"
DB_FILE="$CACHE/db/trivy.db"
if [ ! -f "$DB_FILE" ] || [ -n "$(find "$DB_FILE" -mmin +720 2>/dev/null)" ]; then
  for attempt in 1 2 3; do
    if trivy image --download-db-only --quiet; then break; fi
    echo "Trivy DB download failed (attempt $attempt)"
    sleep 15
  done
fi

EXTRA=()
if [ "$MODE" = "image" ]; then EXTRA+=(--ignore-unfixed); fi
if [ -f "$DB_FILE" ]; then EXTRA+=(--skip-db-update); fi

if ! trivy "$MODE" --scanners vuln --ignore-unfixed --format json --output "$OUT" --quiet "${EXTRA[@]}" "$TARGET"; then
  echo "Trivy failed to run (no usable vulnerability database?)"
  STAGE="$STAGE_NAME" TOOL=trivy STATUS=fail bash "$HERE/report.sh"
  exit $?
fi

count() {
  jq --arg sev "$1" '[.Results[]?.Vulnerabilities[]? | select(.Severity==$sev)] | length' "$OUT"
}
CRIT=$(count CRITICAL); HIGH=$(count HIGH); MED=$(count MEDIUM); LOW=$(count LOW)

jq '{items: ([.Results[]? | .Target as $t | .Vulnerabilities[]?
      | select(.Severity=="CRITICAL" or .Severity=="HIGH")
      | {target: $t, id: .VulnerabilityID, package: .PkgName, installed: .InstalledVersion,
         fixed: .FixedVersion, severity: .Severity}] | .[:25])}' "$OUT" > "trivy-${STAGE_NAME}-details.json"

if [ "$CRIT" -gt 0 ]; then STATUS=fail; elif [ "$HIGH" -gt 0 ]; then STATUS=warn; else STATUS=pass; fi
echo "Trivy ($STAGE_NAME): critical=$CRIT high=$HIGH medium=$MED low=$LOW"

STAGE="$STAGE_NAME" TOOL=trivy STATUS=$STATUS CRITICAL=$CRIT HIGH=$HIGH MEDIUM=$MED LOW=$LOW \
  DURATION=$(( $(date +%s) - START )) DETAILS_FILE="trivy-${STAGE_NAME}-details.json" \
  bash "$HERE/report.sh"