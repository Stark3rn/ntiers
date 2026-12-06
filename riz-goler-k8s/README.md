# riz-goler.fr : partie Kubernetes (ELK · Sécurité · DNS)

Ce dépôt déploie sur Kubernetes **uniquement** :

| Namespace  | Composant      | Hostname DNS        | Exposé sur Tailscale                         |
|------------|----------------|---------------------|-----------------------------------------------|
| `elk`      | Elasticsearch  | `elastic.*`         | non (interne, Logstash + Kibana seulement)    |
| `elk`      | Logstash       | `log.riz-goler.fr`  | `5044` (beats), `5514` tcp+udp (syslog)       |
| `elk`      | Kibana         | `kiba.riz-goler.fr` | HTTPS 443 (Ingress Tailscale)                 |
| `security` | Wazuh manager  | `wzh.riz-goler.fr`  | `1514`, `1515`, `55000`                       |
| `security` | Trivy (server) | `trivy.riz-goler.fr`| `4954`                                        |
| `security` | StepCA         | `ca.riz-goler.fr`   | `9000`                                        |
| `dns`      | Bind9          | `dns.riz-goler.fr`  | `53` udp+tcp                                  |

Le reste de l'architecture (Apache LB, Squid, Varnish, Nginx LB, PHP, Keycloak, captcha, Postfix/MailHog, Redis, HAProxy, MongoDB, NFS, Uptime Kuma) tourne sur **deux autres machines**, reliées au cluster via **Tailscale**.

```
 Machine 1 / Machine 2 ──(tailnet)──►  riz-log:5044/5514   Logstash ─► Elasticsearch ─► Kibana
   filebeat / rsyslog                  riz-wazuh:1514/1515  Wazuh ─(filebeat sidecar)─► Logstash
   wazuh-agent                         riz-ca:9000          StepCA (ACME)
   trivy client                        riz-trivy:4954       Trivy server
   résolveur (split DNS)               riz-dns:53           Bind
```

Les noms `riz-*` sont les hostnames Tailscale créés par l'opérateur (un par Service `*-ts`). Bind publie les noms `*.riz-goler.fr` en CNAME vers ces hostnames.

---

## 1. Prérequis

- Un cluster Kubernetes avec une StorageClass par défaut, `kubectl` configuré, `openssl`.
- Un compte Tailscale et un tailnet. Les 2 autres machines y sont déjà connectées.
- Capacité conseillée : ~6 Go de RAM libres (ES 2 Go, Logstash 1 Go, Kibana 1,5 Go, Wazuh 2 Go max).
- `vm.max_map_count=262144` sur le noeud (l'initContainer d'Elasticsearch le fait s'il peut être privilégié, sinon : `sudo sysctl -w vm.max_map_count=262144` et persistance dans `/etc/sysctl.d/`).

## 2. Installer l'opérateur Tailscale (une seule fois)

1. Dans l'admin Tailscale, **Access controls**, ajoute les tags (voir exemple d'ACL plus bas).
2. **Settings → OAuth clients** : crée un client avec les scopes `Devices Core` (write) et `Auth Keys` (write), tag `tag:k8s-operator`. Note `clientId` et `clientSecret`.
3. Installe l'opérateur :

```bash
helm repo add tailscale https://pkgs.tailscale.com/helmcharts && helm repo update
helm upgrade --install tailscale-operator tailscale/tailscale-operator \
  --namespace tailscale --create-namespace \
  --set-string oauth.clientId="<CLIENT_ID>" \
  --set-string oauth.clientSecret="<CLIENT_SECRET>" \
  --wait
```

4. Active HTTPS dans l'admin Tailscale (**DNS → HTTPS Certificates**), nécessaire pour l'Ingress Kibana.

### Exemple d'ACL (à adapter)

```jsonc
{
  "tagOwners": {
    "tag:k8s-operator": ["autogroup:admin"],
    "tag:k8s":          ["tag:k8s-operator"],
    "tag:infra":        ["autogroup:admin"]   // à poser sur les 2 autres machines
  },
  "acls": [
    // les machines "infra" parlent aux services du cluster
    {"action": "accept", "src": ["tag:infra"],
     "dst": ["tag:k8s:53,443,1514,1515,4954,5044,5514,9000,55000"]},
    // toi (admin) -> tout
    {"action": "accept", "src": ["autogroup:admin"], "dst": ["*:*"]}
  ]
}
```

Pense à taguer les deux machines : `sudo tailscale up --advertise-tags=tag:infra` (ou via l'admin).

## 3. Configurer et déployer

```bash
cp config.env.example config.env
$EDITOR config.env          # TAILNET, M1_IP, M2_IP
chmod +x deploy.sh generate-secrets.sh
./deploy.sh
```

`deploy.sh` : rend les manifests dans `build/` (placeholders `__TAILNET__`, `__M1_IP__`…), crée les secrets (jamais écrasés s'ils existent), puis `kubectl apply`.

Vérifications :

```bash
kubectl get pods -n elk -n security -n dns        # (ou: kubectl get pods -A)
kubectl -n elk logs job/elk-setup                  # doit finir par "OK"
kubectl get svc -A | grep -- '-ts'                 # hostnames/IP tailnet
tailscale status | grep riz-                       # depuis ta machine
```

### Après le 1er déploiement : IP de Bind

Récupère l'IP Tailscale de `riz-dns` (`tailscale status | grep riz-dns`), mets-la dans `BIND_IP` de `config.env`, relance `./deploy.sh` puis `kubectl -n dns rollout restart deploy/bind`.

### Mots de passe

```bash
kubectl -n elk get secret elastic-credentials -o jsonpath='{.data.ELASTIC_PASSWORD}' | base64 -d; echo
kubectl -n security get secret wazuh-credentials -o jsonpath='{.data.API_PASSWORD}' | base64 -d; echo
kubectl -n security get secret trivy-token -o jsonpath='{.data.TRIVY_TOKEN}' | base64 -d; echo
```

Connexion à Kibana : `https://riz-kibana.<TAILNET>` avec l'utilisateur `elastic`. Crée ensuite une *Data view* `riz-*` (champ temps `@timestamp`).

---

## 4. Lier les autres machines

### 4.1 DNS (Bind via Tailscale split DNS)

Dans l'admin Tailscale → **DNS → Nameservers → Add nameserver → Custom** : entre l'IP de `riz-dns`, active **Restrict to domain** et mets `riz-goler.fr`.
Tous les appareils du tailnet résolvent alors `*.riz-goler.fr` via Bind. Teste :

```bash
dig +short log.riz-goler.fr
dig +short @<IP_riz-dns> alb.riz-goler.fr
```

Notes :
- Les conteneurs Docker des machines distantes n'utilisent pas forcément le DNS Tailscale : ajoute `dns: [<IP_riz-dns>]` dans leur compose, ou utilise les hostnames `riz-*.<tailnet>` directement.
- Si tu veux des enregistrements A plutôt que des CNAME, remplace-les dans `30-bind.yaml` par l'IP du proxy (`tailscale status`).
- Zone modifiée = **incrémenter le serial**, `./deploy.sh`, `kubectl -n dns rollout restart deploy/bind`.
- Les enregistrements des machines 1/2 dans `30-bind.yaml` sont une répartition supposée : corrige-la selon ta réalité.

### 4.2 Logs → Logstash (Filebeat)

Sur chaque machine (Nginx, Apache, Varnish, Squid, HAProxy, PHP, Postfix…), installe Filebeat 8.x :

```yaml
# /etc/filebeat/filebeat.yml
filebeat.inputs:
  - type: filestream
    id: web-logs
    paths:
      - /var/log/nginx/*.log
      - /var/log/apache2/*.log
      - /var/log/haproxy.log
      - /var/log/varnish/*.log
      - /var/log/squid/*.log
    fields:
      machine: machine1          # machine2 sur l'autre
      service: web
    fields_under_root: true

output.logstash:
  hosts: ["log.riz-goler.fr:5044"]   # ou riz-log.<tailnet>:5044
```

Pour les conteneurs Docker, utilise l'input `container` (`/var/lib/docker/containers/*/*.log`) avec `add_docker_metadata`.

### 4.3 Syslog (rsyslog)

```conf
# /etc/rsyslog.d/90-riz.conf   (TCP = @@, UDP = @)
*.* @@log.riz-goler.fr:5514
```

`sudo systemctl restart rsyslog`. Les événements arrivent dans `riz-syslog-*`.

### 4.4 Wazuh agents

Sur chaque machine (Debian/Ubuntu, après ajout du dépôt Wazuh 4.9) :

```bash
WAZUH_MANAGER="wzh.riz-goler.fr" apt-get install wazuh-agent
sudo systemctl enable --now wazuh-agent
```

Vérifie l'enrôlement : `kubectl -n security exec wazuh-manager-0 -c wazuh-manager -- /var/ossec/bin/agent_control -l`. Les alertes sont dans `riz-wazuh-*` (Kibana).

### 4.5 Trivy depuis les autres machines

```bash
export TRIVY_TOKEN=<token>
trivy image --server http://trivy.riz-goler.fr:4954 mon-image:tag
```

Le CronJob `trivy-scan` (03:00 chaque nuit) scanne la liste `trivy-images` du fichier `20-trivy.yaml` : **mets-y les images réellement utilisées** sur tes machines. Les rapports arrivent dans `riz-trivy-*`. Pour un registre privé, ajoute un `imagePullSecret`/variables `TRIVY_USERNAME`/`TRIVY_PASSWORD` sur l'initContainer `scan`.

### 4.6 StepCA (certificats internes)

Récupère l'empreinte du root :

```bash
kubectl -n security exec stepca-0 -- step certificate fingerprint certs/root_ca.crt
kubectl -n security exec stepca-0 -- cat certs/root_ca.crt > root_ca.crt
```

Sur chaque machine :

```bash
step ca bootstrap --ca-url https://ca.riz-goler.fr:9000 --fingerprint <EMPREINTE> --install
# ou simplement : copier root_ca.crt dans /usr/local/share/ca-certificates/ && update-ca-certificates
```

Le provisioner ACME s'appelle `acme` :

```bash
# URL ACME : https://ca.riz-goler.fr:9000/acme/acme/directory
REQUESTS_CA_BUNDLE=root_ca.crt certbot certonly --standalone \
  --server https://ca.riz-goler.fr:9000/acme/acme/directory -d alb.riz-goler.fr
```

Pour valider en `http-01`, StepCA doit joindre la machine sur le port 80 par le nom DNS : c'est le cas via Bind, tant que le Pod peut atteindre le tailnet (si ce n'est pas le cas, voir « Limites »).

---

## 5. Exploitation

- Mise à jour d'un composant : changer le tag d'image dans le YAML, `./deploy.sh`.
- Rejouer le setup ELK : `kubectl -n elk delete job elk-setup && kubectl apply -f build/11-elk-setup-job.yaml`.
- Sauvegardes : snapshot des PVC (`elasticsearch-data-*`, `data-wazuh-manager-0`, `data-stepca-0`). **Sauvegarde impérativement le PVC StepCA** (clé racine) et le secret `stepca-secrets`.
- Rétention des logs : crée une politique ILM dans Kibana pour supprimer `riz-*` après N jours.

## 6. Limites et points à valider

- **Versions** : les tags d'images (ES/Logstash/Kibana/Filebeat 8.15.3, Wazuh 4.9.2, Trivy 0.58.0, step-ca 0.28.1, Bind 9.20) sont épinglés mais pas vérifiés contre les dernières releases ; ajuste-les. Garde la même version pour ES, Logstash, Kibana et Filebeat.
- **Wazuh sans indexer/dashboard** : choix volontaire pour s'appuyer sur ELK. L'image `wazuh-manager` embarque un Filebeat prévu pour l'indexer Wazuh ; il peut logguer des erreurs de connexion sans impact sur le manager. À vérifier au 1er démarrage (`kubectl -n security logs wazuh-manager-0 -c wazuh-manager`). Les champs dynamiques des alertes (`data.*`) peuvent provoquer des conflits de mapping dans ES : à surveiller dans les logs Logstash.
- **Elasticsearch single-node, sans TLS interne** (trafic intra-cluster uniquement). Pas de réplication : à faire évoluer si besoin de haute dispo.
- **Beats/syslog sans authentification** : la protection repose sur les ACL Tailscale. Ajoute du mTLS (StepCA peut émettre les certificats) si tu veux aller plus loin.
- **Pods → tailnet** : ce déploiement n'ouvre que le sens *machines → cluster*. Si un Pod doit joindre une machine du tailnet (ex. ACME http-01, scan d'un registre sur le tailnet), ajoute un *egress* de l'opérateur (Service `ExternalName` avec l'annotation `tailscale.com/tailnet-fqdn`).
- **Kibana** : utilise l'URL `https://riz-kibana.<tailnet>` (le CNAME `kiba.riz-goler.fr` donnerait une erreur de certificat).
- Aucune NetworkPolicy n'est fournie ; à ajouter si ton CNI les supporte.
