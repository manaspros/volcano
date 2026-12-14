#!/usr/bin/env bash
# vcjob with PodEvicted->RestartJob is restarted when its replicas are reduced.
set -x
source "$(dirname "$0")/common.sh"
if [ "$1" = install ]; then
  cat > /tmp/sched.conf <<'C'
actions: "enqueue, allocate, backfill"
tiers:
- plugins:
  - name: priority
  - name: gang
    enablePreemptable: false
  - name: conformance
- plugins:
  - name: drf
    enablePreemptable: false
  - name: predicates
  - name: proportion
  - name: nodeorder
C
  install_volcano /tmp/sched.conf
  exit 0
fi
cat <<'Y' | kubectl apply -f -
apiVersion: batch.volcano.sh/v1alpha1
kind: Job
metadata:
  name: scale-down
  namespace: default
spec:
  schedulerName: volcano
  queue: default
  minAvailable: 1
  maxRetry: 3
  policies:
  - event: PodEvicted
    action: RestartJob
  tasks:
  - name: worker
    replicas: 3
    minAvailable: 1
    template:
      spec:
        restartPolicy: Never
        terminationGracePeriodSeconds: 5
        containers:
        - name: main
          image: busybox:1.36
          command: ["sleep", "3600"]
          resources:
            requests: {cpu: 100m, memory: 32Mi}
Y
for i in $(seq 1 60); do
  [ "$(kubectl get vcjob scale-down -o jsonpath='{.status.state.phase}')" = Running ] && [ "$(kubectl get vcjob scale-down -o jsonpath='{.status.running}')" = 3 ] && break
  sleep 2
done
echo "=== before scale down"
kubectl get vcjob scale-down -o jsonpath='{.status}'; echo
kubectl get pods -l volcano.sh/job-name=scale-down -o custom-columns=NAME:.metadata.name,UID:.metadata.uid,PHASE:.status.phase,CREATED:.metadata.creationTimestamp
echo "=== kubectl patch replicas 3 -> 1 at $(date -u +%FT%TZ)"
kubectl patch vcjob scale-down --type=json -p '[{"op":"replace","path":"/spec/tasks/0/replicas","value":1}]'
for i in $(seq 1 30); do
  kubectl get vcjob scale-down -o jsonpath='{.status.state.phase} retryCount={.status.retryCount} running={.status.running} pending={.status.pending}{"\n"}'
  sleep 2
done
echo "=== after scale down"
kubectl get vcjob scale-down -o yaml | sed -n '/^status:/,$p'
kubectl get pods -l volcano.sh/job-name=scale-down -o custom-columns=NAME:.metadata.name,UID:.metadata.uid,PHASE:.status.phase,CREATED:.metadata.creationTimestamp
echo "=== events"
kubectl get events --field-selector involvedObject.name=scale-down --sort-by=.lastTimestamp
echo "=== controller log"
kubectl -n volcano-system logs deploy/volcano-controllers | grep -iE "scale-down" | grep -iE "evict|action|RestartJob|Restarting|delet|state" | tail -40
