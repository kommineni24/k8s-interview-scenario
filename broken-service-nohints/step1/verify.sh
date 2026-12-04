#!/bin/bash
NS=production
LOG=/var/log/lab_events.log
fail() { echo "FAIL: $*"; echo "$(date +%s)|CHECK_FAIL|$*" >> "$LOG" 2>/dev/null; exit 1; }
pass() {
  local msg="PASS"
  if [ -f /tmp/lab_start_epoch ]; then
    local e=$(( $(date +%s) - $(cat /tmp/lab_start_epoch) )); [ "$e" -lt 0 ] && e=0
    msg=$(printf "PASS. Elapsed time: %02dm:%02ds" $((e/60)) $((e%60)))
  fi
  echo "$msg"; echo "$(date +%s)|CHECK_PASS|$msg" >> "$LOG" 2>/dev/null
  # Session summary so the interviewer sees the key numbers on the shared screen without extra commands
  local checks passes hints resets
  checks=$(grep -cE '\|CHECK_(PASS|FAIL)\|' "$LOG" 2>/dev/null); passes=$(grep -c '|CHECK_PASS|' "$LOG" 2>/dev/null)
  hints=$(grep -c '|HINT|' "$LOG" 2>/dev/null); resets=$(grep -c '|RESET|' "$LOG" 2>/dev/null)
  echo
  echo "--- Session summary (for your interviewer) ---"
  echo "Check attempts : ${checks:-0} ($((${checks:-0} - ${passes:-0})) failed before this pass)"
  echo "Hints used     : ${hints:-0}"
  echo "Resets         : ${resets:-0}"
  echo "(Run lab-report for the full report.)"
  exit 0
}
jp() { kubectl get "$@" 2>/dev/null; }

# --- Guardrails: the original workload must still be in place ---
[ "$(jp deploy checkout-api -n $NS -o jsonpath='{.spec.replicas}')" = "2" ] \
  || fail "Deployment checkout-api must keep 2 replicas (found: $(jp deploy checkout-api -n $NS -o jsonpath='{.spec.replicas}'))."

# --- Outcome checks ---
READY=$(jp deploy checkout-api -n $NS -o jsonpath='{.status.readyReplicas}')
[ "${READY:-0}" = "2" ] || fail "Expected 2 ready replicas of checkout-api, found: ${READY:-0}."

EP=$(jp endpoints checkout-service -n $NS -o jsonpath='{.subsets[*].addresses[*].ip}' | wc -w | tr -d ' ')
[ "$EP" = "2" ] || fail "checkout-service should have 2 endpoints, found: $EP."

EP_PORT=$(jp endpoints checkout-service -n $NS -o jsonpath='{.subsets[0].ports[0].port}')
[ "$EP_PORT" = "80" ] || fail "checkout-service endpoints point at port ${EP_PORT:-none}, but the container listens on 80."

# Request through the Service via the API server proxy (works from any host)
if ! kubectl get --raw "/api/v1/namespaces/$NS/services/checkout-service:80/proxy/" --request-timeout=10s 2>/dev/null | grep -qi "nginx"; then
  fail "GET http://checkout-service did not return the nginx page."
fi

pass
