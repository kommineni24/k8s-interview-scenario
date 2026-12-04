#!/bin/bash
# Lab setup (runs while the candidate reads the intro). Also executed by CI against a kind cluster.
exec > >(tee -a /var/log/lab_setup.log) 2>&1
set -u
rm -f /tmp/.lab_ready /tmp/lab_start_epoch
mkdir -p /opt/lab
echo "service-outage (no hints)" > /opt/lab/scenario
echo "25" > /opt/lab/target_minutes
: > /var/log/lab_events.log
echo off > /opt/lab/hints_enabled   # no-hints variant (generated)
echo "$(date +%s)|HINTS_SET|off (default for this variant)" >> /var/log/lab_events.log

# ---------- Live timer shown in the tmux status bar (green -> amber at time-box -> red 5 min later) ----------
cat <<'LABEOF' > /usr/local/bin/lab_elapsed
#!/bin/bash
target=$(( $(cat /opt/lab/target_minutes 2>/dev/null || echo 20) * 60 ))
if [ -f /tmp/lab_start_epoch ]; then
  e=$(( $(date +%s) - $(cat /tmp/lab_start_epoch) )); [ "$e" -lt 0 ] && e=0
  if   [ "$e" -ge $((target + 300)) ]; then c=colour196; s="  OVER TIME"
  elif [ "$e" -ge "$target" ];         then c=colour214; s="  TIME-BOX REACHED"
  else c=colour46; s=""; fi
  printf "#[fg=%s,bold]ELAPSED %02dm:%02ds / %dm%s" "$c" $((e/60)) $((e%60)) $((target/60)) "$s"
else
  printf "#[fg=colour250]Timer starts when you click Start"
fi
LABEOF
chmod +x /usr/local/bin/lab_elapsed

command -v tmux >/dev/null 2>&1 || { apt-get update -qq >/dev/null 2>&1; apt-get install -y -qq tmux >/dev/null 2>&1; }

cat <<'LABEOF' > /root/.tmux.conf
set -g status on
set -g status-interval 1
set -g status-position top
set -g status-style "bg=colour235,fg=colour250"
set -g status-left-length 30
set -g status-left "#[fg=colour46,bold] Interview Lab "
set -g status-right-length 70
set -g status-right "#(/usr/local/bin/lab_elapsed) "
set -g window-status-format ""
set -g window-status-current-format ""
set -g mouse off   # keep native browser selection, copy and paste working
set -g history-limit 50000
LABEOF

# ---------- Candidate shell conveniences + command history for the interviewer report ----------
cat <<'LABEOF' > /root/.vimrc
set tabstop=2 shiftwidth=2 expandtab autoindent
LABEOF

cat <<'LABEOF' > /root/.lab_bashrc
export HISTTIMEFORMAT='%F %T '
export HISTSIZE=10000
shopt -s histappend
PROMPT_COMMAND='history -a'
export EDITOR=vim KUBE_EDITOR=vim
export do='--dry-run=client -o yaml'
alias k=kubectl
source <(kubectl completion bash) 2>/dev/null
complete -o default -F __start_kubectl k 2>/dev/null
# Every terminal tab runs inside tmux so the live timer is always visible.
if [ -n "${PS1:-}" ] && [ -z "${TMUX:-}" ] && command -v tmux >/dev/null 2>&1; then exec tmux; fi
LABEOF
grep -q "lab_bashrc" /root/.bashrc 2>/dev/null || echo '[ -f /root/.lab_bashrc ] && source /root/.lab_bashrc # lab_bashrc' >> /root/.bashrc

# ---------- lab-reset (candidate or interviewer): restore the original broken state ----------
cat <<'LABEOF' > /usr/local/bin/lab-reset
#!/bin/bash
if [ "${1:-}" != "-y" ]; then
  read -r -p "Reset the lab to its ORIGINAL broken state? All your changes will be lost. Type 'yes': " a
  [ "$a" = "yes" ] || { echo "Cancelled."; exit 0; }
fi
echo "Resetting, please wait..."
kubectl delete namespace production --wait=true --timeout=180s --ignore-not-found
kubectl apply -f /opt/lab/manifest.yaml
echo "$(date +%s)|RESET|" >> /var/log/lab_events.log
echo "Done. The lab is back to its original state (the timer keeps running)."
LABEOF
chmod +x /usr/local/bin/lab-reset

# ---------- lab-progress (interviewer): which faults are fixed so far ----------
cat <<'LABEOF' > /usr/local/bin/lab-progress
#!/bin/bash
NS=production
ok() { printf "  [x] %s\n" "$1"; }
no() { printf "  [ ] %s\n" "$1"; }
jp() { kubectl get "$@" 2>/dev/null; }
declare -a LABEL
N=4
LABEL[1]="Missing ConfigMap resolved"
LABEL[2]="Memory limit raised"
LABEL[3]="Readiness probe fixed"
LABEL[4]="Service selector and targetPort fixed"
to_mib() {
  local q="$1"
  case "$q" in
    *Ki) echo $(( ${q%Ki} / 1024 )) ;;
    *Mi) echo "${q%Mi}" ;;
    *Gi) echo $(( ${q%Gi} * 1024 )) ;;
    *M)  echo $(( ${q%M} * 1000000 / 1048576 )) ;;
    *G)  echo $(( ${q%G} * 1000000000 / 1048576 )) ;;
    ''|*[!0-9]*) echo 0 ;;
    *)   echo $(( q / 1048576 )) ;;
  esac
}
C='{.spec.template.spec.containers[0]'
check_1() { DETAIL="ConfigMap checkout-config not found"; jp cm checkout-config -n $NS >/dev/null || [ -z "$(jp deploy checkout-api -n $NS -o jsonpath="$C.envFrom}")" ]; }
check_2() { local l; l=$(jp deploy checkout-api -n $NS -o jsonpath="$C.resources.limits.memory}"); DETAIL="limit now: ${l:-none}"; [ "$(to_mib "$l")" -ge 32 ]; }
check_3() {
  local probe path
  probe=$(jp deploy checkout-api -n $NS -o jsonpath="$C.readinessProbe}")
  path=$(jp deploy checkout-api -n $NS -o jsonpath="$C.readinessProbe.httpGet.path}")
  DETAIL="probe path: ${path:-none}"; [ -n "$probe" ] && [ "$path" != "/healthz" ]
}
check_4() {
  local s p
  s=$(jp svc checkout-service -n $NS -o jsonpath='{.spec.selector.app}'); p=$(jp svc checkout-service -n $NS -o jsonpath='{.spec.ports[0].targetPort}')
  DETAIL="selector ${s:-none}, targetPort ${p:-none}"; [ "$s" = "checkout-api" ] && [ "$p" = "80" ]
}
EXTRA() { return 0; }
SCN=$(cat /opt/lab/scenario 2>/dev/null)
if [ "${1:-}" = "--first-open" ]; then   # used by `hint`: number of the first unfixed fault (0 = all fixed)
  for i in $(seq 1 $N); do check_$i || { echo "$i"; exit 0; }; done
  echo 0; exit 0
fi
echo "Fault progress ($SCN):"
for i in $(seq 1 $N); do
  if check_$i; then ok "$i. ${LABEL[$i]}"; else no "$i. ${LABEL[$i]}  ($DETAIL)"; fi
done
EXTRA
LABEOF
chmod +x /usr/local/bin/lab-progress

# ---------- hint (candidate): progressive nudges for the first problem still open; usage is logged ----------
cat <<'LABEOF' > /opt/lab/hints.txt
1|1|Start with the pod status. What does the STATUS column say, and what does that state mean?
1|2|Describe a pod and read the Events. Which object is it complaining about?
1|3|The pod references a ConfigMap that does not exist in this namespace. Create it, or reconsider the reference.
2|1|The pods now restart repeatedly. Find out why the previous container instance ended.
2|2|In kubectl describe pod, check Last State: the Reason and the Exit Code (137 means it was killed). Compare with resources.limits.
2|3|The memory limit is too low for this container to start. Raise it, do not remove it.
3|1|Running but 0/1 Ready. What decides whether a pod counts as Ready?
3|2|Read the Events for the readiness probe failure and the status code it got. Request the same path yourself from inside the cluster.
3|3|The probe path returns 404. Point it at a path the application serves, and keep the probe.
4|1|The pods are Ready but the Service still has no usable endpoints. How does a Service find its pods?
4|2|Compare the Service selector with the pod labels, and the targetPort with the container port.
4|3|Both the selector and the targetPort need correcting.
LABEOF

cat <<'LABEOF' > /usr/local/bin/hint
#!/bin/bash
if [ "$(cat /opt/lab/hints_enabled 2>/dev/null)" = "off" ]; then
  echo "Hints are not enabled for this interview. Talk through what you see and what you would try next."
  exit 0
fi
f=$(/usr/local/bin/lab-progress --first-open)
if [ "$f" = "0" ] || [ -z "$f" ]; then echo "Everything looks fixed. Click Check, or walk the interviewer through what you changed."; exit 0; fi
n=$(cat "/opt/lab/hints_used_$f" 2>/dev/null || echo 0)
next=$((n + 1))
text=$(awk -F'|' -v f="$f" -v l="$next" '$1==f && $2==l {print $3}' /opt/lab/hints.txt)
if [ -z "$text" ]; then
  echo "No further hints for this problem. Talk through what you have observed and what you would try next."
  exit 0
fi
echo "$next" > "/opt/lab/hints_used_$f"
echo "$(date +%s)|HINT|problem $f, level $next" >> /var/log/lab_events.log
echo "Hint ($next of 3): $text"
LABEOF
chmod +x /usr/local/bin/hint

# ---------- lab-hints (interviewer): turn the candidate's `hint` command on or off ----------
cat <<'LABEOF' > /usr/local/bin/lab-hints
#!/bin/bash
case "${1:-status}" in
  on|off)
    echo "$1" > /opt/lab/hints_enabled
    echo "$(date +%s)|HINTS_SET|$1" >> /var/log/lab_events.log
    echo "Hints are now: $1" ;;
  status) echo "Hints are: $(cat /opt/lab/hints_enabled 2>/dev/null || echo on)" ;;
  *) echo "Usage: lab-hints on|off|status"; exit 1 ;;
esac
LABEOF
chmod +x /usr/local/bin/lab-hints

# ---------- lab-report (interviewer): time, checks, resets, progress, command history ----------
cat <<'LABEOF' > /usr/local/bin/lab-report
#!/bin/bash
LOG=/var/log/lab_events.log
scn=$(cat /opt/lab/scenario 2>/dev/null); target=$(cat /opt/lab/target_minutes 2>/dev/null)
now=$(date +%s); start=0
echo "=============== Interview report: $scn ==============="
if [ -f /tmp/lab_start_epoch ]; then
  start=$(cat /tmp/lab_start_epoch); e=$((now - start))
  printf "Started : %s\nElapsed : %02dm:%02ds (time-box %sm)\n" "$(date -d @"$start" '+%F %T')" $((e/60)) $((e%60)) "$target"
else
  echo "Candidate has not clicked Start yet."
fi
pass=$(grep -c '|CHECK_PASS|' "$LOG"); fail=$(grep -c '|CHECK_FAIL|' "$LOG"); resets=$(grep -c '|RESET|' "$LOG"); hints=$(grep -c '|HINT|' "$LOG")
echo "Check attempts: $((pass + fail)) (passed $pass, failed $fail)   Resets: $resets   Hints used: $hints (hints: $(cat /opt/lab/hints_enabled 2>/dev/null || echo on))"
echo
echo "--- Check / reset / hint history ---"
while IFS='|' read -r ts type detail; do
  off=$((ts - start)); [ "$off" -lt 0 ] && off=0
  printf "[%02d:%02d] %-11s %s\n" $((off/60)) $((off%60)) "$type" "$detail"
done < <(grep -E '\|(CHECK_PASS|CHECK_FAIL|RESET|HINT|HINTS_SET)\|' "$LOG")
echo
echo "--- Progress ---"
/usr/local/bin/lab-progress
echo
echo "--- Candidate commands since Start ---"
ts=0
while IFS= read -r line; do
  if [[ $line =~ ^#([0-9]{9,})$ ]]; then ts=${BASH_REMATCH[1]}; continue; fi
  [ "$ts" -ge "$start" ] || continue
  case "$line" in lab-report*|lab-progress*) continue ;; esac
  off=$((ts - start)); printf "[%02d:%02d] %s\n" $((off/60)) $((off%60)) "$line"
done < <(cat /root/.bash_history 2>/dev/null)
exit 0
LABEOF
chmod +x /usr/local/bin/lab-report

# ---------- Wait for a healthy cluster, then create the broken workload ----------
for i in $(seq 1 90); do
  kubectl get nodes >/dev/null 2>&1 && break
  sleep 2
done
kubectl wait --for=condition=Ready node --all --timeout=180s
kubectl -n kube-system wait --for=condition=Ready pod -l k8s-app=kube-dns --timeout=180s || true

cat <<'YAML' > /opt/lab/manifest.yaml
apiVersion: v1
kind: Namespace
metadata:
  name: production
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: checkout-api
  namespace: production
spec:
  replicas: 2
  selector:
    matchLabels:
      app: checkout-api
  template:
    metadata:
      labels:
        app: checkout-api
        tier: backend
    spec:
      terminationGracePeriodSeconds: 5
      containers:
        - name: nginx
          image: nginx:1.27-alpine
          # Simulates a startup cache warm-up (~10MB transient allocation) before nginx starts.
          # With the 8Mi limit this reliably ends in OOMKilled (exit 137).
          command: ["/bin/sh", "-c"]
          args:
            - 'warm=$(head -c 10000000 /dev/zero | tr "\0" x); unset warm; exec nginx -g "daemon off;"'
          ports:
            - containerPort: 80
          envFrom:
            - configMapRef:
                name: checkout-config
          resources:
            requests:
              cpu: 50m
              memory: 8Mi
            limits:
              cpu: 200m
              memory: 8Mi
          readinessProbe:
            httpGet:
              path: /healthz
              port: 80
            initialDelaySeconds: 2
            periodSeconds: 5
---
apiVersion: v1
kind: Service
metadata:
  name: checkout-service
  namespace: production
spec:
  selector:
    app: checkout-api-v2
  ports:
    - name: http
      port: 80
      targetPort: 8080
---
apiVersion: v1
kind: Pod
metadata:
  name: frontend-client
  namespace: production
  labels:
    app: frontend
    role: web
spec:
  terminationGracePeriodSeconds: 0
  containers:
    - name: curl
      image: curlimages/curl:8.10.1
      command: ["sleep", "86400"]
YAML
kubectl apply -f /opt/lab/manifest.yaml

touch /tmp/.lab_ready
