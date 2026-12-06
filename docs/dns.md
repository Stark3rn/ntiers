# DNS : carte des noms de domaine et des IP

Toutes les résolutions du domaine `riz-goler.fr` sont servies par **BIND** (namespace `dns`, chart [`charts/bind`](../src/kubernetes/charts/bind), zone dans [`values/dns/bind/values.yaml`](../src/kubernetes/values/dns/bind/values.yaml)).

## Règle

**Un service qui en appelle un autre utilise son nom de domaine `*.riz-goler.fr`, jamais une IP ni un `*.svc.cluster.local`.**

Le chiffrement ne change rien aux noms : un pod appelle toujours `xxx.riz-goler.fr` en clair (HTTP, FastCGI, Redis...), et c'est son proxy Linkerd qui chiffre la connexion en mTLS ([securite-reseau.md](securite-reseau.md)).

Chemin d'une requête depuis un pod : `pod -> CoreDNS (kube-dns) -> BIND` (ConfigMap `coredns-custom`, `forward` de `riz-goler.fr` vers la ClusterIP de BIND). Les ClusterIP des Services sont **figées en dur** dans les `values.yaml`, pour que l'enregistrement BIND ne devienne jamais faux.

Deux familles d'adresses :

- **IP de nœud Tailscale** : joignables depuis les postes. Réservées à BIND et aux pages servies en **HTTPS** par Traefik (`web`, `nfs`, `kiba`, `alb`, `mhg`) ; le port 80 ne fait que rediriger vers 443. Utiliser ces noms depuis un poste : [acces-postes.md](acces-postes.md).
- **ClusterIP** : joignables uniquement depuis les pods et les nœuds du cluster.

| Nœud            | IP Tailscale    |
|:----------------|:---------------:|
| `ntiers-lilian` | 100.116.195.94  |
| `kube`          | 100.117.159.127 |
| `kbs`           | 100.74.239.55   |

## Carte nom -> IP

| Nom                    | IP                              | Port(s)      | Cible                          | IP figée dans                              |
|:-----------------------|:--------------------------------|:-------------|:-------------------------------|:-------------------------------------------|
| `ns1`                  | 100.117.159.127                 | 53           | BIND (nœud `kube`)             | -                                          |
| `dns`                  | 100.117.159.127                 | 53           | BIND (hostPort, nœud `kube`)   | -                                          |
| `web`                  | 100.116.195.94, 100.117.159.127 | 443 (80 -> 301) | Traefik -> ingress `nginx-lb`  | -                                          |
| `nfs`                  | 100.116.195.94, 100.117.159.127 | 443 (80 -> 301) | Traefik -> ingress `apache`    | -                                          |
| `kiba`                 | 100.116.195.94, 100.117.159.127 | 443 (80 -> 301) | Traefik -> ingress `kibana`    | -                                          |
| `alb`                  | 100.116.195.94, 100.117.159.127 | 443 (80 -> 301) | Traefik -> ingress `apache-lb` | -                                          |
| `mhg`                  | 100.116.195.94, 100.117.159.127 | 443 (80 -> 301) | Traefik -> ingress `mailhog` (web) | -                                      |
| `nlb`                  | 10.43.96.37                     | 80           | Service `nginx-lb`             | `values/core-web/nginx-lb`                 |
| `php`                  | 10.43.89.247                    | 9000         | Service `php-fpm`              | `values/core-web/php-fpm`                  |
| `apache`               | 10.43.189.143                   | 80           | Service `apache`               | `values/static-web/apache`                 |
| `nfsd`                 | 10.43.26.41                     | 2049         | Service `nfs-server`           | `values/static-web/nfs-server`             |
| `hap-mongo`            | 10.43.39.94                     | 27017        | Service `haproxy-mongodb`      | `values/storage/haproxy-mongodb`           |
| `mdb`                  | 10.43.39.94                     | 27017        | HAProxy MongoDB (voir ci-dessous) | `values/storage/haproxy-mongodb`        |
| `hap-redis`            | 10.43.39.93                     | 6379         | Service `haproxy-redis`        | `values/storage/haproxy-redis`             |
| `rd`                   | 10.43.161.29                    | 6379         | Service `redis-master`         | `values/storage/redis` (`master.service`)  |
| `elastic`              | 10.43.216.100                   | 9200         | Service `elasticsearch`        | `values/elk/elasticsearch`                 |
| `log`                  | 10.43.216.135                   | 5044, 5514, 8080 | Service `logstash`         | `values/elk/logstash`                      |
| `kibana`               | 10.43.216.172                   | 5601         | Service `kibana`               | `values/elk/kibana`                        |
| `trivy`                | 10.43.6.93                      | 4954         | Service `trivy`                | `values/security/trivy`                    |
| `ca`                   | 10.43.65.160                    | 9000         | Service `stepca`               | `values/security/stepca`                   |
| `wzh`                  | 10.43.17.26                     | 1514, 1515, 55000 | Service `wazuh`           | `values/security/wazuh`                    |
| `apache-lb`            | 10.43.100.10                    | 80                  | Service `apache-lb`      | `values/entry-point/apache-lb`             |
| `vrn`                  | 10.43.100.11                    | 8080         | Service `varnish`              | `values/frontal-cache/varnish`             |
| `sqd`                  | 10.43.100.12                    | 3128         | Service `squid`                | `values/frontal-cache/squid`               |
| `kclk`                 | 10.43.100.13                    | 8080         | Service `keycloak`             | `values/oidc/keycloak`                     |
| `captcha`              | 10.43.100.14                    | 8000         | Service `captcha`              | `values/oidc/captcha`                      |
| `post`                 | 10.43.100.15                    | 25           | Service `postfix` (aussi `@` MX) | `values/mail/postfix`                    |
| `mailhog`              | 10.43.100.16                    | 1025, 8025   | Service `mailhog`              | `values/mail/mailhog`                      |
| `bind` (pour CoreDNS)  | 10.43.76.108                    | 53           | Service `bind`                 | `values/dns/bind` (`service.clusterIP`)    |

Noms de [repartition_taches.md](repartition_taches.md) sans enregistrement, car non déployés : `up`.

Noms ajoutés, absents du tableau de répartition : `php` (`web.*` est pris par l'ingress), `apache` (`nfs.*` est pris par l'ingress), `kibana` (`kiba.*` est pris par l'ingress), `apache-lb` (`alb.*` est pris par l'ingress), `mailhog` (`mhg.*` est pris par l'ingress) et `nfsd` (serveur NFS).

## Qui appelle qui (par nom)

| Appelant   | Appelé                  | Nom utilisé                | Configuré dans                             |
|:-----------|:------------------------|:---------------------------|:-------------------------------------------|
| `nginx-lb` | `php-fpm`               | `php.riz-goler.fr:9000`    | `values/core-web/nginx-lb` (`phpFpm.host`) |
| `php-fpm`  | HAProxy (Redis)         | `hap-redis.riz-goler.fr:6379` | `values/core-web/php-fpm` (`REDIS_HOST`)   |
| `php-fpm`  | HAProxy (MongoDB)       | `hap-mongo.riz-goler.fr:27017` | `values/core-web/php-fpm` (`MONGODB_URI`)  |
| `php-fpm`  | contenu statique        | `nfs.riz-goler.fr`         | `values/core-web/php-fpm` (`STATIC_BASE_URL`) |
| HAProxy Redis | Redis                | `rd.riz-goler.fr:6379`     | `values/storage/haproxy-redis` (`be_redis`) |
| Logstash, Kibana | Elasticsearch     | `elastic.riz-goler.fr:9200` | `values/elk/{logstash,kibana}` (`elasticsearch.url`) |
| Wazuh (Filebeat) | Logstash          | `log.riz-goler.fr:5044`    | `values/security/wazuh` (`filebeat.logstashHost`) |
| DaemonSet `filebeat` | Logstash          | `log.riz-goler.fr:5044`    | `values/elk/filebeat` (`logstash.hosts`) |
| cert-manager | StepCA (ACME)         | `ca.riz-goler.fr:9000` (HTTPS) | `values/security/stepca-issuer` (`acmeServer`) |
| CronJob `trivy-scan` | Trivy, Logstash | `trivy.riz-goler.fr:4954`, `log.riz-goler.fr:8080` | `values/security/trivy` (`scan.*`) |
| `apache-lb` | `varnish`              | `vrn.riz-goler.fr:8080`    | `values/entry-point/apache-lb`             |
| `apache-lb` | `squid`                | `sqd.riz-goler.fr:3128`    | `values/entry-point/apache-lb`             |
| `varnish`  | `nginx-lb`              | `nlb.riz-goler.fr:80`      | `values/frontal-cache/varnish`             |
| `varnish`  | `apache` (statique)     | `apache.riz-goler.fr:80`   | `values/frontal-cache/varnish`             |
| `squid`    | `keycloak`              | `kclk.riz-goler.fr:8080`   | `values/frontal-cache/squid`               |
| `squid`    | `captcha`               | `captcha.riz-goler.fr:8000`| `values/frontal-cache/squid`               |
| `postfix`  | `mailhog` (relais SMTP) | `mailhog.riz-goler.fr:1025` | `values/mail/postfix`                      |
| CoreDNS    | BIND                    | IP `10.43.76.108`          | `charts/bind` (`coredns-custom`)           |

## Exceptions (IP ou nom Kubernetes conservés)

1. **CoreDNS -> BIND** : la directive `forward` n'accepte qu'une IP.
2. **Montages NFS d'Apache et de PHP-FPM (memes)** : le kubelet monte le volume depuis l'hôte du nœud, dont le résolveur ne passe pas par BIND. Les PV utilisent l'IP `10.43.26.41`. À remplacer par `nfsd.riz-goler.fr` quand le split DNS Tailscale sera en place sur les nœuds.
3. **HAProxy -> pods MongoDB** : les membres du replicaset sont des pods d'un StatefulSet (`mongodb-N.mongodb-headless...`). Leur IP est éphémère et leur identité est un nom Kubernetes que MongoDB utilise en interne. Ils ne peuvent pas être figés.
4. **`mdb`** : MongoDB n'a pas de Service non-headless, donc `mdb` pointe sur le HAProxy MongoDB (`hap-mongo`), par lequel passe tout le trafic MongoDB.

## Ajouter ou modifier un service

1. Figer la ClusterIP dans le `values.yaml` du service (`service.clusterIP`, ou la clé équivalente du chart). Choisir une IP libre de `10.43.0.0/16` : `kubectl get svc -A -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,IP:.spec.clusterIP`.
2. Ajouter l'enregistrement dans `zone.records` de `values/dns/bind/values.yaml`.
3. **Incrémenter `zone.serial`** puis `helmfile -f helmfiles/dns/bind/helmfile.yaml apply` (le pod BIND redémarre tout seul, la config est checksumée).
4. Mettre à jour la carte ci-dessus.
5. Le champ `spec.clusterIP` d'un Service est immuable : pour changer une IP existante, supprimer le Service avant de réappliquer.