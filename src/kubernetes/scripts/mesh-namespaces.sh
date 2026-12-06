#!/usr/bin/env bash
# Active l'injection Linkerd (mTLS) dans les namespaces applicatifs. Idempotent.
# Appelé par le hook postsync de helmfiles/mesh/linkerd ; relançable à la main.
# Les pods déjà démarrés ne sont injectés qu'à leur prochain redémarrage
# (kubectl rollout restart, cf. docs/securite-reseau.md).
set -euo pipefail

# Namespaces dans le mesh. Hors mesh : kube-system (sauf Traefik, injecté par
# HelmChartConfig), dns (BIND : UDP + hostPort), cert-manager (déjà en TLS :
# API, webhook, ACME HTTPS), linkerd. Pods exclus par annotation dans leur
# chart : stepca, nfs-server.
NAMESPACES=(core-web static-web storage elk security entry-point frontal-cache oidc mail)

for ns in "${NAMESPACES[@]}"; do
    kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
    kubectl annotate namespace "$ns" linkerd.io/inject=enabled --overwrite >/dev/null
done

# SMTP : le serveur parle en premier, la détection de protocole attendrait 10 s.
# Ports opaques (toujours en mTLS, sans détection) : 25/587 (Postfix), 1025 (MailHog).
kubectl annotate namespace mail config.linkerd.io/opaque-ports=25,587,1025 --overwrite >/dev/null

echo "injection Linkerd activée : ${NAMESPACES[*]}"
