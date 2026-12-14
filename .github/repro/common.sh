# shared helpers; expects cwd = volcano source checkout
install_volcano() {
  local conf="$1"
  kubectl apply -f installer/namespace.yaml
  helm install volcano installer/helm/chart/volcano --namespace volcano-system \
    --set basic.image_tag_version=repro --set basic.image_pull_policy=IfNotPresent \
    --set custom.scheduler_log_level=4 \
    --set-file custom.scheduler_config_override="$conf" --wait --timeout 5m
  for i in $(seq 1 60); do kubectl get queue default >/dev/null 2>&1 && break; sleep 2; done
  kubectl -n volcano-system get pods -o wide
  kubectl -n volcano-system get cm volcano-scheduler-configmap -o jsonpath='{.data}'; echo
}
