#!/usr/bin/env bash
# Crée les secrets s'ils n'existent pas (idempotent : ne régénère jamais un secret existant).
set -euo pipefail

rand() { openssl rand -hex "${1:-16}"; }

create_if_missing() {
  local ns="$1" name="$2"; shift 2
  if kubectl -n "$ns" get secret "$name" >/dev/null 2>&1; then
    echo "= secret $ns/$name existe déjà, conservé"
  else
    kubectl -n "$ns" create secret generic "$name" "$@"
    echo "+ secret $ns/$name créé"
  fi
}

create_if_missing elk elastic-credentials \
  --from-literal=ELASTIC_PASSWORD="$(rand 16)" \
  --from-literal=KIBANA_SYSTEM_PASSWORD="$(rand 16)" \
  --from-literal=LOGSTASH_PASSWORD="$(rand 16)" \
  --from-literal=KIBANA_ENC_KEY="$(rand 24)"

# Wazuh impose majuscule + minuscule + chiffre + symbole
create_if_missing security wazuh-credentials \
  --from-literal=API_USERNAME=wazuh-wui \
  --from-literal=API_PASSWORD="$(rand 12)Aa1!"

create_if_missing security stepca-secrets \
  --from-literal=PASSWORD="$(rand 24)"

create_if_missing security trivy-token \
  --from-literal=TRIVY_TOKEN="$(rand 24)"

echo
echo "Pour lire un mot de passe :"
echo "  kubectl -n elk get secret elastic-credentials -o jsonpath='{.data.ELASTIC_PASSWORD}' | base64 -d"
