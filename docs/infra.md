# Infrastructure

Documentation technique de l'infrastructure physique et logicielle du projet `ntiers`.

## Sommaire

- [Infrastructure physique](#infrastructure-physique)
- [Système](#système)
- [Réseau](#réseau)
- [Cluster](#cluster)
- [Services](#services)

## Infrastructure physique

![Schéma ntiers-hardware](diagrams/ntiers-hardware.svg)

| Machine                  | Owner    | CPU | RAM (Go) |
|:-------------------------|:---------|:---:|:--------:|
| HP Laptop                | Lilian   | 16  | 16       |
| HP Victus Laptop (VM)    | Alain    | 10  | 8        |
| Lenovo Thinkpad P50 (VM) | Celestin | 6   | 24       |

## Système

Toutes les machines tournent sous **Ubuntu 26.04**.

| Hostname        | Owner    |
|:----------------|:---------|
| `ntiers-lilian` | Lilian   |
| `kube`          | Celestin |
| `kbs`           | Alain    |

## Réseau

Pour que nos machines puissent communiquer à tout moment, nous utilisons un réseau virtuel [Tailscale](https://tailscale.com/) (offre Basic gratuite).

| Hostname        |  IP  Tailscale  |
|:----------------|:---------------:|
| `ntiers-lilian` | 100.116.195.94  |
| `kube`          | 100.117.159.127 |
| `kbs`           | 100.74.239.55   |

## Cluster

Les machines sont regroupées dans un cluster Kubernetes déployé avec [k3s](https://k3s.io/), installé directement sur Ubuntu 26.04. Le cluster compte **1 master** et **2 workers**.

| Hostname        | Rôle   | Owner    |
|:----------------|:-------|:---------|
| `kube`          | master | Celestin |
| `ntiers-lilian` | worker | Lilian   |
| `kbs`           | worker | Alain    |

Les nœuds communiquent exclusivement via Tailscale : chacun doit déclarer `node-ip` et `flannel-iface: tailscale0` dans `/etc/rancher/k3s/config.yaml`. Procédure et dépannage : [k3s-cluster.md](k3s-cluster.md).

## Services

Les services sont exposés sous le domaine `riz-goler.fr`.

![Diagramme ntiers-services V2](diagrams/ntiers-services-v2.svg)

Source éditable : [`ntiers-services-v2.drawio`](diagrams/ntiers-services-v2.drawio) (draw.io). Version précédente (V1, sans HTTPS ni mTLS, HAProxy unique) : [`ntiers-services.svg`](diagrams/ntiers-services.svg).

Ce qui change par rapport à la V1 :

- **HTTPS partout** : toutes les pages (`web`, `nfs`, `alb`, `kiba`, `mhg`) passent par Traefik en HTTPS, avec des certificats StepCA émis par cert-manager ; HTTP redirige vers HTTPS, le NodePort 30080 a disparu.
- **mTLS entre services** : Linkerd chiffre et authentifie tout le trafic entre pods, sa CA est signée par la racine StepCA. Détail et exceptions (DNS, montages NFS) : [securite-reseau.md](securite-reseau.md).
- **Deux HAProxy** : un pour Redis, un pour MongoDB (qui n'envoie qu'au PRIMARY).
- **Memes** : le site accepte des images, stockées sur le serveur NFS et servies par Apache (`nfs.*/memes/`).
- **Logs** : un Filebeat par nœud envoie les logs de tous les pods à Logstash, consultables dans Kibana.

| Catégorie            | Services                                     |
|:---------------------|:---------------------------------------------|
| DNS Server           | Bind                                         |
| Entry Point          | Apache LB                                    |
| Frontal cache        | Varnish, Squid                               |
| Ingress              | Traefik (HTTPS)                              |
| Static Web Server    | Apache, serveur NFS                          |
| Core Web Application | Nginx LB, PHP-FPM                            |
| OIDC                 | Keycloak, Django captcha                     |
| Storage              | HAProxy Redis, HAProxy MongoDB, Redis, MongoDB |
| Mail Service         | Postfix, MailHog                             |
| ELK Stack            | Filebeat, Logstash, Elasticsearch, Kibana    |
| Sécurité             | Trivy, Wazuh, StepCA, cert-manager           |
| Service mesh         | Linkerd (mTLS)                               |
| Monitoring           | Uptime Kuma (prévu, non déployé)             |

Le détail des sous-domaines et la répartition de la configuration par personne sont dans [repartition_taches.md](repartition_taches.md).

La carte complète nom de domaine -> IP et la règle de résolution entre services sont dans [dns.md](dns.md).
