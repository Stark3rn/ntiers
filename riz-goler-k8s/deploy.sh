#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

[ -f config.env ] || { echo "Copie config.env.example en config.env et remplis-le."; exit 1; }
set -a; . ./config.env; set +a

command -v kubectl >/dev/null || { echo "kubectl introuvable"; exit 1; }

if ! kubectl get ingressclass tailscale >/dev/null 2>&1; then
  echo "ATTENTION : l'opérateur Tailscale ne semble pas installé (IngressClass 'tailscale' absente)."
  echo "Voir README.md, section 2. Les Services *-ts resteront en <pending> sans lui."
fi

# Rendu des manifests : remplacement des placeholders __XXX__
rm -rf build && mkdir build
for f in [0-9]*.yaml; do
  sed -e "s|__TAILNET__|${TAILNET}|g" \
      -e "s|__M1_IP__|${M1_IP}|g" \
      -e "s|__M2_IP__|${M2_IP}|g" \
      -e "s|__BIND_IP__|${BIND_IP}|g" \
      "$f" > "build/$f"
done

if grep -R -n -E '__[A-Z0-9_]+__' build/ ; then
  echo "Placeholders non remplacés (voir ci-dessus)."; exit 1
fi

kubectl apply -f build/00-namespaces.yaml
./generate-secrets.sh
kubectl apply -f build/

echo
echo "Déployé. Suivi : kubectl get pods -A | grep -E 'elk|security|dns'"
echo "IP/hostnames tailnet : kubectl get svc -A | grep -- '-ts'"
