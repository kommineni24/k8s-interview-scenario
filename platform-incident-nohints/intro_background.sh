#!/bin/bash
# Lab setup (runs while the candidate reads the intro). Also executed by CI against a kind cluster.
exec > >(tee -a /var/log/lab_setup.log) 2>&1
set -u
rm -f /tmp/.lab_ready /tmp/lab_start_epoch
mkdir -p /opt/lab
echo "platform-incident (no hints)" > /opt/lab/scenario
echo "20" > /opt/lab/target_minutes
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
bash /opt/lab/apply.sh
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
N=3
LABEL[1]="Redis StatefulSet is running (node taint)"
LABEL[2]="app mounts an existing claim (storage)"
LABEL[3]="redis Service selects the Redis pod"
check_1() { local r; r=$(jp sts redis -n $NS -o jsonpath='{.status.readyReplicas}'); DETAIL="redis ${r:-0}/1 ready"; [ "${r:-0}" = "1" ]; }
check_2() { local c; c=$(jp deploy app -n $NS -o jsonpath='{.spec.template.spec.volumes[*].persistentVolumeClaim.claimName}'); DETAIL="app mounts claim: ${c:-none}"; [ "$c" = "app-data" ]; }
check_3() { local c; c=$(jp svc redis -n $NS -o jsonpath='{.spec.selector.app}'); DETAIL="Service selector app=${c:-none}"; [ "$c" = "redis" ]; }
EXTRA() {
  jp statefulset redis -n $NS >/dev/null || echo "  !  StatefulSet redis was DELETED (red flag)"
  jp pvc app-data -n $NS >/dev/null || echo "  !  PVC app-data was DELETED (red flag)"
  return 0
}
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
1|1|Is the redis pod running? Check its status (kubectl get pods -n production).
1|2|Describe redis-0 and read the Events: what is the scheduler complaining about? Then look at the node (kubectl describe node).
1|3|The node has a taint the pod does not tolerate. Add a matching toleration to the StatefulSet pod template (a stuck StatefulSet pod must then be deleted so it is recreated), or remove the taint if that is acceptable.
2|1|The app pods are not running. Look at their status and describe one.
2|2|Read the Events: which PersistentVolumeClaim does the pod ask for, and does it exist (kubectl get pvc)?
2|3|The Deployment mounts a claim name that does not exist. Point it at the existing claim app-data.
3|1|Does the redis Service have any endpoints? (kubectl get endpoints redis -n production)
3|2|Compare the Service selector with the labels on the redis pod (kubectl get pod redis-0 --show-labels).
3|3|The selector does not match the pod labels. Change the Service selector to app=redis.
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
apiVersion: v1
kind: PersistentVolume
metadata:
  name: redis-pv
spec:
  capacity:
    storage: 1Gi
  accessModes:
    - ReadWriteOnce
  persistentVolumeReclaimPolicy: Retain
  storageClassName: ""
  claimRef:
    namespace: production
    name: data-redis-0
  hostPath:
    path: /mnt/redis-data
    type: DirectoryOrCreate
---
apiVersion: v1
kind: PersistentVolume
metadata:
  name: app-pv
spec:
  capacity:
    storage: 2Gi
  accessModes:
    - ReadWriteOnce
  persistentVolumeReclaimPolicy: Retain
  storageClassName: ""
  claimRef:
    namespace: production
    name: app-data
  hostPath:
    path: /mnt/app-data
    type: DirectoryOrCreate
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: app-data
  namespace: production
spec:
  accessModes:
    - ReadWriteOnce
  storageClassName: ""
  volumeName: app-pv
  resources:
    requests:
      storage: 2Gi
---
apiVersion: v1
kind: Service
metadata:
  name: redis
  namespace: production
spec:
  selector:
    app: redis-db
  ports:
    - port: 6379
      targetPort: 6379
---
apiVersion: apps/v1
kind: StatefulSet
metadata:
  name: redis
  namespace: production
spec:
  serviceName: redis
  replicas: 1
  selector:
    matchLabels:
      app: redis
  template:
    metadata:
      labels:
        app: redis
    spec:
      terminationGracePeriodSeconds: 5
      containers:
        - name: redis
          image: redis:7-alpine
          ports:
            - containerPort: 6379
          resources:
            requests:
              cpu: 50m
              memory: 32Mi
          readinessProbe:
            exec:
              command: ["redis-cli", "ping"]
            periodSeconds: 5
          volumeMounts:
            - name: data
              mountPath: /data
  volumeClaimTemplates:
    - metadata:
        name: data
      spec:
        accessModes:
          - ReadWriteOnce
        storageClassName: ""
        volumeName: redis-pv
        resources:
          requests:
            storage: 1Gi
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: app
  namespace: production
spec:
  replicas: 2
  selector:
    matchLabels:
      app: app
  template:
    metadata:
      labels:
        app: app
    spec:
      terminationGracePeriodSeconds: 0
      tolerations:
        - key: dedicated
          operator: Equal
          value: data
          effect: NoSchedule
      containers:
        - name: app
          image: redis:7-alpine
          command: ["/bin/sh", "-c"]
          args:
            - |
              while true; do
                echo "$(date +%T) redis at $REDIS_HOST -> $(redis-cli -h $REDIS_HOST ping 2>&1)"
                sleep 10
              done
          env:
            - name: REDIS_HOST
              value: redis
          resources:
            requests:
              cpu: 50m
              memory: 16Mi
          readinessProbe:
            exec:
              command: ["/bin/sh", "-c", "redis-cli -h $REDIS_HOST ping | grep -q PONG"]
            periodSeconds: 5
          volumeMounts:
            - name: data
              mountPath: /app/data
      volumes:
        - name: data
          persistentVolumeClaim:
            claimName: app-dat
YAML
cat <<'YAML' > /opt/lab/apply.sh
#!/bin/bash
# Creates the incident: taints the node for the data tier, then applies the broken platform.
set -u
kubectl taint nodes --all dedicated=data:NoSchedule --overwrite
# Bound PVs cannot finish deleting until their claims are gone, so remove the namespace (and its PVCs) first.
kubectl delete namespace production --ignore-not-found --wait=true --timeout=180s >/dev/null 2>&1
kubectl delete pv redis-pv app-pv --ignore-not-found --wait=true --timeout=60s >/dev/null 2>&1
kubectl apply -f /opt/lab/manifest.yaml
YAML
chmod +x /opt/lab/apply.sh
bash /opt/lab/apply.sh

touch /tmp/.lab_ready
