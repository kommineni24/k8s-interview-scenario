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

# --- Guardrails: the data tier must be fixed, not replaced ---
[ "$(jp statefulset redis -n $NS -o jsonpath='{.spec.replicas}')" = "1" ] || fail "StatefulSet redis must remain with 1 replica."
jp deploy app -n $NS >/dev/null || fail "Deployment app is missing."
[ "$(jp deploy app -n $NS -o jsonpath='{.spec.replicas}')" = "2" ] || fail "app must keep 2 replicas."
jp pvc app-data -n $NS >/dev/null || fail "PersistentVolumeClaim app-data must remain."
CLAIMS=$(jp deploy app -n $NS -o jsonpath='{.spec.template.spec.volumes[*].persistentVolumeClaim.claimName}')
[ "$CLAIMS" = "app-data" ] || fail "app must mount the PersistentVolumeClaim app-data (found: ${CLAIMS:-none})."

# --- Outcome checks ---
RR=$(jp sts redis -n $NS -o jsonpath='{.status.readyReplicas}')
[ "${RR:-0}" = "1" ] || fail "redis is not ready (${RR:-0}/1)."

AR=$(jp deploy app -n $NS -o jsonpath='{.status.readyReplicas}')
[ "${AR:-0}" = "2" ] || fail "app has ${AR:-0}/2 ready replicas."

EP=$(jp endpoints redis -n $NS -o jsonpath='{.subsets[*].addresses[*].ip}')
[ -n "$EP" ] || fail "Service redis has no endpoints."

OUT=$(kubectl exec -n $NS deploy/app -- sh -c 'redis-cli -h $REDIS_HOST ping' 2>&1)
case "$OUT" in *PONG*) ;; *) fail "The app cannot reach Redis (redis-cli ping returned: $OUT)." ;; esac

pass
