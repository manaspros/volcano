#!/usr/bin/env bash
# A PodGroup in a non-leaf queue stops scheduling of every queue when capacity hierarchy is enabled.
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
  - name: capacity
    enableHierarchy: true
  - name: nodeorder
C
  install_volcano /tmp/sched.conf
  exit 0
fi
job() {
cat <<Y | kubectl apply -f -
apiVersion: batch.volcano.sh/v1alpha1
kind: Job
metadata:
  name: $1
  namespace: default
spec:
  schedulerName: volcano
  queue: $2
  minAvailable: 1
  tasks:
  - name: main
    replicas: 1
    template:
      spec:
        restartPolicy: Never
        containers:
        - name: main
          image: busybox:1.36
          command: ["sleep", "3600"]
          resources:
            requests: {cpu: 100m, memory: 32Mi}
Y
}
wait_phase() { for i in $(seq 1 30); do p=$(kubectl get vcjob $1 -o jsonpath='{.status.state.phase}'); [ "$p" = Running ] && break; sleep 2; done; echo "job $1 phase=$p"; }
cat <<'Y' | kubectl apply -f -
apiVersion: scheduling.volcano.sh/v1beta1
kind: Queue
metadata:
  name: team-a
spec:
  parent: root
  reclaimable: true
---
apiVersion: scheduling.volcano.sh/v1beta1
kind: Queue
metadata:
  name: team-a-dev
spec:
  parent: team-a
  reclaimable: true
---
apiVersion: scheduling.volcano.sh/v1beta1
kind: Queue
metadata:
  name: team-b
spec:
  parent: root
  reclaimable: true
Y
sleep 5
kubectl get queues
echo "=== step 1: job in leaf queue team-b before the bad PodGroup"
job before team-b; wait_phase before
echo "=== step 2: create a PodGroup in non-leaf queue team-a"
cat <<'Y' | kubectl apply -f -
apiVersion: scheduling.volcano.sh/v1beta1
kind: PodGroup
metadata:
  name: pg-on-parent
  namespace: default
spec:
  queue: team-a
  minMember: 1
Y
echo "admission result: $?"
sleep 5
echo "=== step 3: new jobs in leaf queues team-b and team-a-dev"
job after-b team-b; job after-dev team-a-dev
sleep 40
kubectl get vcjob,podgroup -A
kubectl get pods -o wide
kubectl describe podgroup -l volcano.sh/job-name=after-b | tail -8
echo "=== scheduler log"
kubectl -n volcano-system logs deploy/volcano-scheduler > /tmp/sched.log
grep -E "not leaf queue|non-leaf Queue|failed to check queue's hierarchical|is not a leaf queue" /tmp/sched.log | sed -E 's/^[EWI][0-9]+ [0-9:.]+ +[0-9]+ //' | sort | uniq -c
grep -E "not leaf queue|non-leaf Queue|failed to check queue's hierarchical" /tmp/sched.log | head -3
echo "=== step 4: delete the PodGroup on team-a"
kubectl delete podgroup pg-on-parent
wait_phase after-b; wait_phase after-dev
kubectl get vcjob,podgroup -A
