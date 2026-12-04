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

# --- Guardrails: the fix must not work by removing the safeguards ---
jp pod frontend-client -n $NS >/dev/null || fail "Pod frontend-client is missing (run lab-reset to restore the lab)."
D="{.spec.template.spec.containers[0]"
[ "$(jp deploy checkout-api -n $NS -o jsonpath='{.spec.replicas}')" = "2" ] || fail "Deployment checkout-api must keep 2 replicas."
[ -n "$(jp deploy checkout-api -n $NS -o jsonpath="$D.resources.limits.memory}")" ] || fail "checkout-api must keep a memory limit (raise it, do not remove it)."
[ -n "$(jp deploy checkout-api -n $NS -o jsonpath="$D.readinessProbe}")" ] || fail "checkout-api must keep a readiness probe (fix it, do not remove it)."

# --- Outcome checks ---
READY=$(jp deploy checkout-api -n $NS -o jsonpath='{.status.readyReplicas}')
[ "${READY:-0}" = "2" ] || fail "checkout-api does not have 2 ready replicas (current: ${READY:-0})."

for count in $(jp pods -n $NS -l app=checkout-api --field-selector=status.phase=Running \
    -o jsonpath='{.items[*].status.containerStatuses[0].restartCount}'); do
  [ "$count" -le 2 ] || fail "A checkout-api pod keeps restarting (restartCount: $count)."
done

EP=$(jp endpoints checkout-service -n $NS -o jsonpath='{.subsets[*].addresses[*].ip}' | wc -w | tr -d ' ')
[ "$EP" = "2" ] || fail "checkout-service does not have 2 endpoints (current: $EP)."

EP_PORT=$(jp endpoints checkout-service -n $NS -o jsonpath='{.subsets[0].ports[0].port}')
[ "$EP_PORT" = "80" ] || fail "checkout-service endpoints target port ${EP_PORT:-none}, expected 80."

CODE=$(kubectl exec -n $NS frontend-client -- curl -s -o /dev/null -w '%{http_code}' --max-time 5 http://checkout-service 2>/dev/null)
[ "$CODE" = "200" ] || fail "frontend-client could not reach http://checkout-service (HTTP ${CODE:-000})."

pass
