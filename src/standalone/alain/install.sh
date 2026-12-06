#!/usr/bin/env bash
# ==============================================================================
# Test AUTONOME des services d'Alain sur UNE VM Ubuntu (k3s mono-nœud).
#   k3s + helm + helmfile -> BIND (zone réelle du dépôt) -> doublures nlb/apache
#   -> mailhog, postfix, keycloak, captcha, squid, varnish, apache-lb
# Usage : sudo ./install.sh        (relançable sans risque)
# Ensuite : ./smoke-test.sh
# ==============================================================================
set -euo pipefail

HELM_VERSION="${HELM_VERSION:-v3.16.2}"
HELMFILE_VERSION="${HELMFILE_VERSION:-1.1.0}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml

log() { printf '\n[*] %s\n' "$*"; }

[[ "$EUID" -eq 0 ]] || { echo "[!] Lance ce script avec sudo." >&2; exit 1; }

case "$(uname -m)" in
  x86_64)  ARCH=amd64 ;;
  aarch64) ARCH=arm64 ;;
  *) echo "[!] Architecture non supportée : $(uname -m)" >&2; exit 1 ;;
esac

log "1/7 Prérequis système"
apt-get update -y
apt-get install -y curl ca-certificates tar

log "2/7 k3s (mono-nœud, kubeconfig lisible)"
if ! command -v k3s >/dev/null; then
  curl -sfL https://get.k3s.io | K3S_KUBECONFIG_MODE=644 sh -
else
  echo "k3s déjà installé."
fi
until k3s kubectl get nodes >/dev/null 2>&1; do echo "  attente de l'API k3s..."; sleep 3; done
k3s kubectl wait --for=condition=Ready node --all --timeout=180s
until k3s kubectl -n kube-system get deploy/coredns >/dev/null 2>&1; do echo "  attente de la création de coredns..."; sleep 2; done
k3s kubectl -n kube-system rollout status deploy/coredns --timeout=180s
ln -sf /usr/local/bin/k3s /usr/local/bin/kubectl 2>/dev/null || true

log "3/7 Helm ${HELM_VERSION} et helmfile ${HELMFILE_VERSION}"
if ! command -v helm >/dev/null; then
  tmp="$(mktemp -d)"
  curl -fsSL "https://get.helm.sh/helm-${HELM_VERSION}-linux-${ARCH}.tar.gz" | tar -xz -C "$tmp"
  install -m 0755 "$tmp/linux-${ARCH}/helm" /usr/local/bin/helm
  rm -rf "$tmp"
fi
if ! command -v helmfile >/dev/null; then
  tmp="$(mktemp -d)"
  curl -fsSL "https://github.com/helmfile/helmfile/releases/download/v${HELMFILE_VERSION}/helmfile_${HELMFILE_VERSION}_linux_${ARCH}.tar.gz" | tar -xz -C "$tmp" helmfile
  install -m 0755 "$tmp/helmfile" /usr/local/bin/helmfile
  rm -rf "$tmp"
fi
helm version --short
helmfile --version

log "4/7 DNS : BIND avec la zone riz-goler.fr du dépôt"
NODE="$(k3s kubectl get nodes -o jsonpath='{.items[0].metadata.name}')"
cat > "$HERE/generated-bind.yaml" <<YAML
# Généré par install.sh : test autonome, BIND sur ce nœud, sans hostPort 53.
nodeSelector:
  kubernetes.io/hostname: ${NODE}
hostPort:
  enabled: false
YAML
helmfile -f "$HERE/helmfile.base.yaml" sync
k3s kubectl -n dns rollout status deploy/bind --timeout=180s

log "5/7 Doublures de nginx-lb et apache (services de Lilian), CoreDNS -> BIND"
k3s kubectl apply -f "$HERE/standins.yaml"
k3s kubectl -n standin rollout status deploy/standin-nlb --timeout=180s
k3s kubectl -n standin rollout status deploy/standin-apache --timeout=180s
k3s kubectl -n kube-system rollout restart deploy/coredns
k3s kubectl -n kube-system rollout status deploy/coredns --timeout=180s

log "6/7 Déploiement des services d'Alain (helmfile sync)"
helmfile -f "$HERE/helmfile.alain.yaml" sync

log "7/7 Attente des pods (Keycloak et captcha peuvent prendre 1 à 3 min)"
for target in mail/mailhog mail/postfix oidc/keycloak oidc/captcha frontal-cache/squid frontal-cache/varnish entry-point/apache-lb; do
  ns="${target%%/*}"; name="${target##*/}"
  k3s kubectl -n "$ns" rollout status "deploy/$name" --timeout=600s
done

# kubeconfig pour l'utilisateur qui a lancé sudo
if [[ -n "${SUDO_USER:-}" ]]; then
  home="$(getent passwd "$SUDO_USER" | cut -d: -f6)"
  mkdir -p "$home/.kube"
  cp /etc/rancher/k3s/k3s.yaml "$home/.kube/config"
  chown -R "$SUDO_USER:$(id -gn "$SUDO_USER")" "$home/.kube"
fi

IP="$(hostname -I | awk '{print $1}')"
log "Terminé. Entry Point : kubectl -n entry-point port-forward svc/apache-lb 18080:80, puis http://127.0.0.1:18080/"
echo "    Test complet : ./smoke-test.sh"
