#!/usr/bin/env bash
# Retire les services d'Alain (et BIND/doublures du test autonome). Option --k3s : désinstalle aussi k3s.
set -uo pipefail
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
helmfile -f "$HERE/helmfile.alain.yaml" destroy
k3s kubectl delete -f "$HERE/standins.yaml" --ignore-not-found
helmfile -f "$HERE/helmfile.base.yaml" destroy
k3s kubectl -n kube-system delete cm coredns-custom --ignore-not-found
k3s kubectl -n kube-system rollout restart deploy/coredns
k3s kubectl delete pvc -n oidc --all --ignore-not-found   # données Keycloak
[[ "${1:-}" == "--k3s" ]] && /usr/local/bin/k3s-uninstall.sh
echo "Nettoyage terminé."
