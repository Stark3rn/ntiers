# Helmfiles du cluster ntiers

Arborescence destinée à accueillir, pour chaque service installé dans le cluster k3s, sa définition d'installation (`helmfiles/`) et sa configuration (`values/`) - deux dossiers séparés, sur le même principe qu'un `values.yaml` externalisé d'un chart Helm.

```
kubernetes/
├── charts/                 # charts Helm locaux, pour notre propre code (pas de chart vendeur)
│   └── <service>/
├── helmfiles/              # "quoi installer" : repo/chart local + version
│   └── <catégorie>/
│       └── <service>/
│           └── helmfile.yaml
└── values/                 # "comment le configurer" : values.yaml du chart
    └── <catégorie>/
        └── <service>/
            └── values.yaml
```

- `<catégorie>` reprend les catégories de [docs/infra.md](../../docs/infra.md).
- Pour un service tiers, `helmfile.yaml` référence un chart vendeur publié. Pour notre propre code applicatif, `helmfile.yaml` référence un chart local sous `charts/`.
- Chaque `helmfile.yaml` référence son `values.yaml` par chemin relatif, et peut être appliqué indépendamment : `helmfile -f helmfiles/<catégorie>/<service>/helmfile.yaml apply`.
- [`helmfiles/helmfile.yaml`](helmfiles/helmfile.yaml) agrège tous les services déclarés, dans l'ordre où ils doivent être installés. `helmfile -f helmfiles/helmfile.yaml apply` installe/mets à jour tout le cluster en une fois.

## DNS (BIND)

Tous les services s'appellent entre eux par leur nom `*.riz-goler.fr`, résolu par **BIND** (chart [`charts/bind`](charts/bind), zone dans [`values/dns/bind/values.yaml`](values/dns/bind/values.yaml)). Les ClusterIP des Services sont figées en dur dans chaque `values.yaml` pour rester alignées avec la zone. Carte nom -> IP, exceptions et procédure d'ajout d'un service : [docs/dns.md](../../docs/dns.md).

Le hostPort 53 de BIND est restreint à l'IP Tailscale de `kube` (`hostPort.hostIP`) : sans cette restriction, le portmap CNI capture aussi le DNS local du nœud (stub `systemd-resolved` en `127.0.0.53`), et `kube` ne résout plus les registres d'images (`ImagePullBackOff`).

## Storage

MongoDB (replicaset, 2 nœuds + 1 arbitre) et Redis (1 master + 2 replicas) sont exposés en interne au cluster via **deux HAProxy**, un par base, qui font office de load balancer TCP : `haproxy-mongodb` (`hap-mongo.riz-goler.fr:27017`, alias `mdb`) et `haproxy-redis` (`hap-redis.riz-goler.fr:6379`) - cf. [`values/storage/haproxy-mongodb`](values/storage/haproxy-mongodb/values.yaml) et [`values/storage/haproxy-redis`](values/storage/haproxy-redis/values.yaml) pour le détail des frontends/backends, et les limites de ce type de LB face à des bases répliquées (pas de détection du primary).

## Static Web Server

Un serveur **NFS** interne au cluster (`nfs-server`) exporte un volume, monté comme docroot par des pods **Apache** (`apache`) - ceux-ci se contentent de servir ce qui a été déposé sur le partage. Le contenu (actuellement le site statique `riz-goler` : `about.html`, logos, CSS) est injecté au démarrage par un initContainer à partir d'un ConfigMap défini dans [`values/static-web/apache/values.yaml`](values/static-web/apache/values.yaml) - source "propre" de ces fichiers : [`src/static/riz-goler/`](../static/riz-goler/).

Le type de volume Kubernetes `nfs` exige le paquet `nfs-common` sur les nœuds qui montent ce volume (installé par les scripts de config)

### Dépannage : pod Apache bloqué en `Init:0/1`

Le montage NFS est fait par le **kubelet, sur l'hôte du nœud** (pas dans un pod), tant que le volume n'est pas monté, l'initContainer ne démarre pas.
Diagnostic : `kubectl describe pod -n static-web <pod-apache>`, section *Events* (`FailedMount`).

Cause fréquente : `Failed to resolve server ...`. Le kubelet monte depuis l'hôte, qui ne résout ni `*.svc.cluster.local` ni forcément `riz-goler.fr`. Le PV pointe donc sur la **ClusterIP figée** du `nfs-server` (`10.43.26.41`, définie dans les deux values). Le champ `spec.nfs.server` d'un PV est immuable : après modification, supprimer le PV/PVC avant de réappliquer (`kubectl delete pvc -n static-web apache-nfs-pvc; kubectl delete pv apache-nfs-pv`). Les données restent dans le PVC du `nfs-server`.


## Core Web Application

NGINX LB (`nginx-lb`) termine le HTTP et forwarde tout en FastCGI vers l'application PHP-FPM (`php-fpm`), qui accède à Redis/MongoDB via les HAProxy `hap-redis` et `hap-mongo` de la catégorie storage. Image PHP à construire depuis [`src/docker/php-fpm/`](../docker/php-fpm/), c'est l'app **riz-goler** : un site de blagues et de memes, sans compte. La page "à propos" et les images vivent côté static-web.

**Memes** (`/memes`) : php-fpm monte le partage NFS du site statique (PV `php-fpm-nfs-pv`, `nfs.enabled` dans ses values) et écrit chaque image envoyée dans `memes/` (créé par l'initContainer `memes-dir`, propriétaire `www-data`). Apache la sert ensuite sous `https://nfs.riz-goler.fr/memes/<fichier>` ; titre, pseudo et nom de fichier vont dans la collection MongoDB `memes`. Limites : 8 Mo par image (PHP, `uploads.ini` de l'image), 10 Mo par requête (`client_max_body_size` de nginx-lb), JPEG/PNG/GIF/WebP vérifiés sur le contenu, nom de fichier aléatoire.

NGINX n'a pas de copie du code applicatif : tout est forwardé en FastCGI vers un front controller unique (`/app/public/index.php`), c'est l'app PHP qui route selon `REQUEST_URI`.

### Image PHP-FPM (GitHub Container Registry)

L'image est publiée sur `ghcr.io/stark3rn/ntiers/php-fpm` (cf. [`values/core-web/php-fpm/values.yaml`](values/core-web/php-fpm/values.yaml)). Tous les nœuds la téléchargent eux-mêmes : plus aucun import manuel.

- **Build automatique** : le workflow [`.github/workflows/php-fpm-image.yml`](../../.github/workflows/php-fpm-image.yml) construit et pousse l'image (`:latest` et `:<sha du commit>`) à chaque push sur `main` qui modifie `src/docker/php-fpm/`. Il peut aussi être lancé à la main (onglet *Actions* > *Run workflow*).
- **Premier push** : le paquet est créé **privé** par défaut. Le passer en public (GitHub > profil/organisation > *Packages* > `ntiers/php-fpm` > *Package settings* > *Change visibility*), sinon les nœuds obtiennent un `ImagePullBackOff` (`401`/`403`).
- **Déployer une nouvelle version** (`pullPolicy: Always` retélécharge `:latest` à chaque démarrage de pod) :
  ```bash
  kubectl rollout restart deployment/php-fpm -n core-web
  kubectl get pods -n core-web -o wide
  ```
- **Build local** (test) : `cd src/docker/php-fpm && docker build --network host -t ghcr.io/stark3rn/ntiers/php-fpm:latest .` (`--network host` : sur un hôte où le réseau bridge de Docker est indisponible, `operation not supported`, le `pecl install` échoue sinon).
- **Si on garde le paquet privé** : créer un secret `docker-registry` dans `core-web` (token avec `read:packages`) et ajouter `imagePullSecrets` au Deployment du chart.


## ELK Stack

Namespace `elk`, quatre charts locaux : [`elasticsearch`](charts/elasticsearch) (single-node, sans TLS interne), [`logstash`](charts/logstash), [`kibana`](charts/kibana) et [`filebeat`](charts/filebeat) (logs des pods). Les mots de passe sont dans le Secret `elastic-credentials`, créé par le chart `elasticsearch` au premier install (c'est pourquoi il est installé en premier). Ce Secret n'est ensuite jamais régénéré (`lookup`) et n'est pas supprimé par un uninstall (`resource-policy: keep`).

- Logstash (`log.riz-goler.fr`) : beats `5044`, syslog `5514` TCP/UDP, HTTP `8080` (rapports Trivy). Index `riz-<k8s|beats|syslog|wazuh|trivy>-AAAA.MM.JJ`.
- Kibana : `https://kiba.riz-goler.fr` (ingress Traefik), utilisateur `elastic`. Un sidecar `data-views` crée au démarrage les *data views* listées dans `dataViews` (logs des pods, Wazuh, Trivy, syslog, beats, `riz-*`) : rien à créer à la main.
- **Logs de tous les pods** : un seul agent par nœud, le DaemonSet `filebeat` (pas d'agent dans chaque pod). Il lit `/var/log/containers/*.log` sur l'hôte (ce que containerd écrit pour chaque conteneur, comme `kubectl logs`), ajoute namespace, pod, conteneur, nœud et labels (`add_kubernetes_metadata`), et envoie à Logstash avec le tag `kubernetes` -> index `riz-k8s-*`, **conservés 7 jours** (politique ILM `riz-k8s-7j` de `ilmPolicies`, posée par l'initContainer de Logstash). Les logs de pods déjà supprimés (jobs terminés) arrivent sans métadonnées `kubernetes.*`. Ignorer un namespace : `excludeNamespaces` dans [`values/elk/filebeat`](values/elk/filebeat/values.yaml).
- Les utilisateurs internes (`kibana_system`, `logstash_internal` + rôle `logstash_writer`) sont configurés par un initContainer de Kibana / Logstash, idempotent, à chaque démarrage du pod. Celui de Logstash pose aussi les index templates de `indexTemplates` (dont `riz-trivy` : scores CVSS en `float`, sinon conflits de mapping et rapports rejetés). Un template ne s'applique qu'aux index créés après lui.
- Logstash : 2Gi de limite mémoire, les rapports Trivy (plusieurs Mo) le faisaient tuer (`OOMKilled`) à 1Gi.
- Les nœuds doivent accepter `vm.max_map_count=262144` : un initContainer privilégié le fixe (désactivable : `sysctlInitContainer.enabled`).

## Sécurité

Namespace `security`, trois charts locaux :

- [`trivy`](charts/trivy) : serveur Trivy (`trivy.riz-goler.fr:4954`, Secret `trivy-token`) + CronJob nocturne qui scanne `scan.images` et envoie les rapports à Logstash. **Tenir la liste à jour** avec les images déployées.
- [`wazuh`](charts/wazuh) : Wazuh manager seul (`wzh.riz-goler.fr` : `1514` agents, `1515` enrôlement, `55000` API, Secret `wazuh-credentials`). Pas d'indexer ni de dashboard Wazuh : un sidecar Filebeat envoie `alerts.json` à Logstash. Le Filebeat intégré à l'image logge des erreurs vers `wazuh.indexer`, sans impact.
- [`stepca`](charts/stepca) : CA interne avec provisioner ACME (`https://ca.riz-goler.fr:9000/acme/acme/directory`). Un sidecar `publish-root` copie le certificat racine dans le ConfigMap `security/stepca-root`. **Sauvegarder** le PVC `data-stepca-0` et le Secret `stepca-secrets` (clé racine et son mot de passe).

### HTTPS (toutes les pages)

`web`, `nfs`, `alb`, `kiba` et `mhg` (`*.riz-goler.fr`) sont en HTTPS, avec des certificats signés par StepCA :

1. [`cert-manager`](helmfiles/security/cert-manager/helmfile.yaml) (chart jetstack, namespace `cert-manager`) ;
2. [`stepca-issuer`](charts/stepca-issuer) : ClusterIssuer ACME `stepca`, qui lit la racine dans `security/stepca-root` (l'apply échoue avec un message clair si stepca n'a pas encore publié sa racine) ; défi `http-01` servi par Traefik ;
3. dans les charts `nginx-lb`, `apache-static`, `apache-lb`, `kibana` et `mailhog`, `ingress.tls.enabled: true` ajoute l'annotation `cert-manager.io/cluster-issuer`, la section `tls` (Secret `<release>-tls`, renouvelé automatiquement) et un second Ingress `-http` qui redirige le port 80 vers HTTPS (Middleware Traefik `redirectScheme`).

Les certificats StepCA durent 24 h ; cert-manager les renouvelle seul. Pour que les navigateurs les acceptent, installer la racine sur les postes : [docs/acces-postes.md](../../docs/acces-postes.md#https--faire-confiance-à-la-ca-du-cluster). Si une release reste en `failed` après un premier échec (ex. webhook cert-manager pas prêt), `helmfile apply` ne la retente pas : `helmfile ... sync` (cf. [docs/k3s-cluster.md](../../docs/k3s-cluster.md)).

Raccorder une machine (agents Wazuh, Filebeat, rsyslog, client Trivy, certificats StepCA) et lire les mots de passe : [docs/elk-securite.md](../../docs/elk-securite.md).

### mTLS entre services (Linkerd)

Tout le trafic entre pods est chiffré et authentifié par **Linkerd** (namespace `linkerd`, helmfiles [`mesh/linkerd-crds`](helmfiles/mesh/linkerd-crds/helmfile.yaml) et [`mesh/linkerd`](helmfiles/mesh/linkerd/helmfile.yaml)) : un proxy par pod, injecté dans les namespaces listés par [`scripts/mesh-namespaces.sh`](scripts/mesh-namespaces.sh) et dans Traefik ([`charts/traefik-config`](charts/traefik-config)). La CA du mesh est signée par la racine StepCA (sidecar `linkerd-issuer` du chart `stepca`). Les applications ne changent pas. Détail, exceptions (DNS, NFS, sondes), vérification et pièges : [docs/securite-reseau.md](../../docs/securite-reseau.md).

## Entry Point, Frontal cache, OIDC, Mail (Alain)

Chaîne de requêtes : `Apache LB (alb) -> Varnish (vrn) -> nginx-lb / apache` pour le site, et `Apache LB -> Squid (sqd) -> Keycloak (kclk) / captcha` pour `/auth` et `/captcha`. Les formulaires de blagues et de memes exigent un captcha : php-fpm appelle directement `captcha.riz-goler.fr:8000` (variable `CAPTCHA_URL`) pour obtenir l'image (relayée en data URI) puis vérifier la réponse ; ces pages sont envoyées en `Cache-Control: no-store` pour que Varnish ne partage pas un même défi. Postfix (`post`) relaie tout le courrier vers MailHog (`mailhog`). Tous s'appellent par leur nom `*.riz-goler.fr` (zone BIND), ClusterIP figées `10.43.100.10` à `.16`.

Depuis les postes : `https://alb.riz-goler.fr/` (point d'entrée, `/auth` Keycloak, `/captcha`) et `https://mhg.riz-goler.fr/` (interface MailHog), via des Ingress Traefik en HTTPS (StepCA). Les ClusterIP portent les noms `apache-lb` et `mailhog`. Plus de `NodePort` : test sans DNS par `kubectl -n entry-point port-forward svc/apache-lb 18080:80`. Configurer le DNS d'un poste : [docs/acces-postes.md](../../docs/acces-postes.md). Les pods Varnish, Squid et Apache LB attendent (initContainer) que BIND résolve leurs backends avant de démarrer.

Test sur une VM seule, avant de rejoindre le cluster : [`src/standalone/alain/`](../standalone/alain/README.md).

