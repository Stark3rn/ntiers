# Sécurité réseau : HTTPS et mTLS

Tout le trafic du projet est chiffré et authentifié, à trois niveaux :

| Niveau | Trajet | Mécanisme | Certificats |
|:-------|:-------|:----------|:------------|
| Postes -> cluster | navigateur -> `*.riz-goler.fr` | **HTTPS** terminé par Traefik, HTTP redirigé vers HTTPS | StepCA (ACME, via cert-manager), 24 h, renouvelés seuls |
| Service -> service | tout pod -> tout pod (HTTP, FastCGI, Redis, MongoDB, SMTP, Beats...) | **mTLS Linkerd** (chiffrement + identité du client et du serveur) | CA Linkerd signée par la racine StepCA, certificats de pod 24 h |
| Nœud -> nœud | trafic entre `kube`, `kbs`, `ntiers-lilian` | **WireGuard** (Tailscale, interface `tailscale0` du VXLAN flannel) | clés Tailscale |

Les applications n'ont pas été modifiées : elles parlent toujours HTTP, FastCGI ou leur protocole natif à `xxx.riz-goler.fr`. C'est le proxy Linkerd de chaque pod qui chiffre la connexion en sortie et la déchiffre à l'arrivée, après avoir vérifié le certificat de l'autre côté.

## Chaîne de confiance

```
Riz Goler CA Root CA  (StepCA, pathlen 1, 10 ans)
├── Riz Goler CA Intermediate CA  (StepCA, pathlen 0)
│   └── certificats HTTPS des Ingress (ACME http-01, 24 h) : web, nfs, alb, kiba, mhg
└── identity.linkerd.cluster.local  (CA émettrice Linkerd, pathlen 0, 1 an)
    └── certificats des proxys (1 par pod, identité = compte de service, 24 h)
```

- La racine est publiée par StepCA dans `security/stepca-root` (ConfigMap). Les postes l'importent pour faire confiance aux sites : [acces-postes.md](acces-postes.md#https--faire-confiance-à-la-ca-du-cluster).
- La CA Linkerd est générée par le sidecar `linkerd-issuer` du pod StepCA (chart [`stepca`](../src/kubernetes/charts/stepca), `linkerdIssuer`), signée par la **racine** (l'intermédiaire de StepCA a `pathlen 0` et ne peut pas signer une CA). Le sidecar la publie dans `linkerd/linkerd-identity-issuer` (Secret) avec la racine (`linkerd/linkerd-identity-trust-roots`), et la **régénère 30 jours avant expiration** ; Linkerd recharge le Secret à chaud. Aucune clé de CA n'est générée par Linkerd ou cert-manager.
- Le même sidecar émet aussi les certificats TLS des **webhooks Linkerd** (injection, validation : Secrets `linkerd/<webhook>-k8s-tls`, signés par la racine, clé PKCS#8). Le helmfile Linkerd lit la racine dans le cluster ([`values/mesh/linkerd/webhooks.yaml.gotmpl`](../src/kubernetes/values/mesh/linkerd/webhooks.yaml.gotmpl)). Sans cela, le chart Linkerd regénère ces certificats à chaque rendu et `helmfile apply` redémarre Linkerd à chaque fois. Le sidecar vérifie ses Secrets chaque minute et recrée ceux qui manquent.
- StepCA lui-même est **hors mesh** : la CA du mesh ne doit pas dépendre du mesh pour démarrer. Ses clients (cert-manager) lui parlent en HTTPS natif.

## Ce qui est dans le mesh

Injection activée par namespace (annotation `linkerd.io/inject=enabled`, posée par [`scripts/mesh-namespaces.sh`](../src/kubernetes/scripts/mesh-namespaces.sh), hook du helmfile Linkerd) :

`core-web`, `static-web`, `storage`, `elk`, `security`, `entry-point`, `frontal-cache`, `oidc`, `mail`, plus **Traefik** (`kube-system`, mode `ingress`, via le HelmChartConfig de [`charts/traefik-config`](../src/kubernetes/charts/traefik-config)).

Liens dont le mTLS a été constaté sur les compteurs des proxys (identité du client vue par le serveur, 06/12/2026) ; les autres liens entre pods injectés suivent le même chemin :

| Client | Serveur | Protocole |
|:-------|:--------|:----------|
| Traefik | nginx-lb, Apache statique, Apache LB, Kibana, MailHog | HTTP |
| Apache LB | Varnish, Squid | HTTP |
| Varnish | nginx-lb | HTTP |
| Squid | Keycloak, captcha | HTTP |
| nginx-lb | php-fpm | FastCGI |
| php-fpm | HAProxy Redis / MongoDB -> Redis, MongoDB | Redis, MongoDB |
| Redis replicas, MongoDB | Redis master, MongoDB (réplication) | Redis, MongoDB |
| Postfix | MailHog | SMTP |
| Filebeat (DaemonSet) | Logstash | Beats |
| Logstash, Kibana | Elasticsearch | HTTP |

## Exceptions (hors mTLS), et pourquoi

| Trafic | Raison | Protection |
|:-------|:-------|:-----------|
| DNS (CoreDNS -> BIND, postes -> BIND) | UDP, non pris en charge par Linkerd ; BIND sur `hostPort` | WireGuard entre nœuds et postes (Tailscale) |
| Montages NFS (php-fpm, Apache) | montés par le **noyau du nœud** (kubelet), pas par un pod : aucun proxy sur le trajet | WireGuard entre nœuds |
| Sondes du kubelet (readiness/liveness) | viennent du nœud lui-même | trafic local au nœud |
| cert-manager | déjà tout en TLS (API Kubernetes, webhook, ACME HTTPS vers StepCA) | TLS natif |
| StepCA | hors mesh volontairement (voir plus haut) | HTTPS natif |
| Machines hors cluster -> Logstash / Wazuh | l'hôte n'est pas dans le mesh | WireGuard (Tailscale) ; Wazuh chiffre ses agents |

Il n'y a plus aucun port HTTP en clair ouvert sur les nœuds : le NodePort 30080 d'Apache LB a été supprimé, tout passe par Traefik (port 443 ; le port 80 ne fait que rediriger).

## Déploiement

Ordre dans [`helmfiles/helmfile.yaml`](../src/kubernetes/helmfiles/helmfile.yaml), avant toute application (un pod n'est injecté **qu'à sa création**) :

1. `mesh/linkerd-crds` : CRDs, crée le namespace `linkerd` ;
2. `security/stepca` : publie la CA Linkerd et la racine dans `linkerd` (le helmfile attend que le sidecar soit prêt) ;
3. `mesh/linkerd` : plan de contrôle sur cette CA, hook d'injection des namespaces, Traefik injecté ;
4. `security/cert-manager` puis `security/stepca-issuer` : certificats HTTPS des Ingress.

**Première mise en place sur un cluster existant** : les pods déjà lancés n'ont pas de proxy. Les redémarrer une fois :

```bash
for ns in storage static-web core-web mail oidc frontal-cache entry-point elk security; do
  kubectl rollout restart -n $ns deploy,sts,ds
done
kubectl rollout restart -n kube-system deploy/traefik
```

## Vérifier

```bash
kubectl get pods -n linkerd                          # destination, identity, proxy-injector prêts
kubectl get certificate -A                           # tous READY=True
kubectl get secret -n linkerd linkerd-identity-issuer -o jsonpath='{.data.tls\.crt}' | base64 -d \
  | openssl x509 -noout -subject -issuer -enddate    # émise par « Riz Goler CA Root CA »

# Pods sans proxy alors qu'ils devraient en avoir un (à redémarrer) :
for ns in storage static-web core-web mail oidc frontal-cache entry-point elk security; do
  kubectl get pods -n $ns -o jsonpath='{range .items[*]}{.metadata.name} {.metadata.annotations.linkerd\.io/inject} {.spec.initContainers[*].name}{"\n"}{end}' \
    | awk -v ns=$ns '$0 !~ /linkerd-proxy/ && $2!="disabled" {print ns"/"$1}'
done
```

Preuve du mTLS sur un pod : ses compteurs de connexions entrantes, par identité du client (`tls="true"` = mTLS).

```bash
kubectl -n core-web port-forward deploy/php-fpm 14191:4191 &
curl -s localhost:14191/metrics | grep '^tcp_open_total{direction="inbound"' | grep -v ':4191"'
# ... target_addr="0.0.0.0:9000",tls="true",client_id="default.core-web.serviceaccount.identity..." 12
kill %1
```

`no_tls_reason="no_tls_from_remote"` au rythme d'une connexion toutes les 10 s environ = sondes du kubelet (normal). `loopback` = trafic interne au pod.

## Pièges rencontrés

| Symptôme | Cause | Correction |
|:---------|:------|:-----------|
| Redis (ou tout port « opaque ») : `Connection reset` / `I/O error` côté client, logs du proxy client : `Connecting server.addr=<ip>:4143 ... Connection refused` | Les charts Bitnami créent une **NetworkPolicy** qui n'autorise que le port applicatif ; pour les ports opaques, le proxy client se connecte au port **4143** du proxy serveur | `networkPolicy.extraIngress` ports 4143 et 4191 dans les values de `storage/*` |
| Pod sans proxy après un incident | Le webhook d'injection était indisponible (`failurePolicy: Ignore`) : pod créé sans proxy | redémarrer le pod |
| Traefik jamais injecté | Le webhook de Linkerd ignore `kube-system` par défaut | `proxyInjector.namespaceSelector` dans [`values/mesh/linkerd`](../src/kubernetes/values/mesh/linkerd/values.yaml) |
| mTLS refusé vers/depuis `kube`, certificat « pas encore valide » | Horloge de `kube` en retard (~16 min) | TEMPORAIRE : `identity.issuer.clockSkewAllowance: 30m` (certificats antidatés) ; revenir à `20s` une fois l'horloge corrigée ([k3s-cluster.md](k3s-cluster.md#horloges-des-nœuds)) |
| `not primary` sur les écritures MongoDB | HAProxy répartissait sur le primary et le secondary | check `isMaster` dans [`values/storage/haproxy-mongodb`](../src/kubernetes/values/storage/haproxy-mongodb/values.yaml) : seul le PRIMARY reçoit le trafic |
| `linkerd-destination` en `CrashLoopBackOff`, conteneur `policy` : `failed to read TLS key: could not load private key` | Le policy-validator (Rust) n'accepte que les clés PKCS#8 (`BEGIN PRIVATE KEY`), pas SEC1 (`BEGIN EC PRIVATE KEY`) | le sidecar convertit la clé (`step crypto key format --pkcs8`) ; supprimer les Secrets `*-k8s-tls` pour les faire régénérer |
| Keycloak annonce `http://alb.riz-goler.fr:443/...` | Apache LB écrasait `X-Forwarded-Proto` par `http` | `RequestHeader setifempty` dans [`charts/apache-lb`](../src/kubernetes/charts/apache-lb/values.yaml) |
