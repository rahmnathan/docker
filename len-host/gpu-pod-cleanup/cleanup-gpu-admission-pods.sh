#!/bin/bash
# Deletes pods that failed with UnexpectedAdmissionError. After an unclean reboot the kubelet
# re-admits GPU pods before the NVIDIA device plugin registers the GPU; those pods fail permanently
# while their Deployments create healthy replacements. Kubernetes never garbage-collects them on its own.
set -euo pipefail
/usr/local/bin/k3s kubectl get pods -A --field-selector=status.phase=Failed \
  -o jsonpath='{range .items[?(@.status.reason=="UnexpectedAdmissionError")]}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}' |
while read -r ns name; do
  [ -n "$name" ] || continue
  echo "deleting $ns/$name (UnexpectedAdmissionError)"
  /usr/local/bin/k3s kubectl delete pod -n "$ns" "$name" --wait=false
done
