# Accéder aux services depuis un poste

Les pages des services sont servies sous `*.riz-goler.fr`. Ce domaine n'existe pas sur Internet : il est résolu par le **BIND du cluster** ([dns.md](dns.md)), joignable sur l'IP Tailscale du nœud `kube`, `100.117.159.127`, port 53. Il faut donc :

1. que le poste soit **connecté au tailnet** (`tailscale status`) ;
2. qu'il envoie les requêtes DNS `riz-goler.fr` à ce BIND (méthodes ci-dessous).

## Pages accessibles

| Adresse                                         | Service                              | Identifiants                                     |
|:------------------------------------------------|:-------------------------------------|:-------------------------------------------------|
| http://alb.riz-goler.fr/                        | **Point d'entrée** : Apache LB -> Varnish -> site Riz-Goler | -                         |
| http://alb.riz-goler.fr/auth/admin/             | Console Keycloak (Apache LB -> Squid) | `admin` / `admin.password` de `values/oidc/keycloak` |
| http://alb.riz-goler.fr/captcha/                | Captcha (Apache LB -> Squid)         | -                                                |
| http://web.riz-goler.fr/                        | Site Riz-Goler (nginx-lb, sans cache) | -                                               |
| http://nfs.riz-goler.fr/about.html              | Site statique (Apache / NFS)         | -                                                |
| http://kiba.riz-goler.fr/                       | Kibana (logs, alertes Wazuh, rapports Trivy) | `elastic` / cf. [elk-securite.md](elk-securite.md#mots-de-passe) |
| http://mhg.riz-goler.fr/                        | MailHog : mails relayés par Postfix  | -                                                |

Ces noms pointent sur les IP Tailscale des nœuds, où Traefik (port 80) route selon le nom demandé. **Il faut utiliser le nom, pas l'IP** : `http://100.117.159.127/` répond 404. Apache LB répond aussi sur `http://<IP d'un nœud>:30080/` (NodePort), sans DNS.

Les autres noms de la zone (`php`, `hap`, `log`, `kclk`, `mailhog`...) se résolvent aussi, mais vers des **ClusterIP** (`10.43.x.x`), joignables seulement depuis les pods et les nœuds : pas depuis un poste.

## Méthode 1 (recommandée) : split DNS Tailscale

À faire **une fois, pour tout le tailnet**, par un admin du tailnet :

1. Console Tailscale > **DNS** > **Nameservers** > **Add nameserver** > **Custom...**
2. Adresse : `100.117.159.127`.
3. Cocher **Restrict to domain** (split DNS) et saisir `riz-goler.fr`. Enregistrer.

Chaque appareil du tailnet qui accepte le DNS Tailscale (par défaut ; sinon `sudo tailscale set --accept-dns=true`) envoie alors les requêtes `*.riz-goler.fr` au BIND, et uniquement celles-là : le reste du DNS du poste ne change pas. Rien à installer sur les postes, et ça marche aussi sous Windows, macOS, Android et iOS.

Sous Linux avec `systemd-resolved`, Tailscale ajoute le domaine de routage `~riz-goler.fr` sur l'interface `tailscale0` :

```bash
resolvectl status tailscale0      # "DNS Domain: ... ~riz-goler.fr"
```

## Méthode 2 : sur un seul poste Linux (systemd-resolved)

Sans accès à la console Tailscale. Fichier `/etc/systemd/resolved.conf.d/riz-goler.conf` :

```ini
[Resolve]
DNS=100.117.159.127
Domains=~riz-goler.fr
```

```bash
sudo systemctl restart systemd-resolved
```

`~riz-goler.fr` est un domaine **de routage** : seules les requêtes `*.riz-goler.fr` partent vers BIND, qui ne fait pas de récursion. Le reste continue de passer par les DNS habituels.

**macOS** : fichier `/etc/resolver/riz-goler.fr` contenant `nameserver 100.117.159.127`.
**Windows** (PowerShell admin) : `Add-DnsClientNrptRule -Namespace ".riz-goler.fr" -NameServers "100.117.159.127"`.

## Dépannage : `/etc/hosts`

Dernier recours, sans passer par le DNS du cluster (à mettre à jour à la main si les IP changent) :

```
100.117.159.127  alb.riz-goler.fr web.riz-goler.fr nfs.riz-goler.fr kiba.riz-goler.fr mhg.riz-goler.fr
```

## Vérifier

```bash
resolvectl query alb.riz-goler.fr          # Linux : doit renvoyer 100.116.195.94 / 100.117.159.127
nslookup alb.riz-goler.fr                  # tous systèmes
dig @100.117.159.127 alb.riz-goler.fr +short   # interroge BIND directement (contourne la config du poste)
curl -I http://alb.riz-goler.fr/           # HTTP/1.1 200
```

| Symptôme | Cause probable |
|:---------|:---------------|
| `dig @100.117.159.127` répond, mais `resolvectl query` échoue | La méthode 1 ou 2 n'est pas en place (ou `--accept-dns=false`) |
| `dig @100.117.159.127` ne répond pas | Poste hors du tailnet, nœud `kube` éteint, ou pod BIND arrêté (`kubectl get pods -n dns`) |
| La page répond 404 | Accès par IP au lieu du nom, ou le nom n'a pas d'Ingress (ClusterIP) |
| Délai d'attente sur une adresse `10.43.x.x` | Nom de service interne : non joignable depuis un poste (voir « Pages accessibles ») |

BIND ne tourne que sur `kube` (hostPort 53) : si ce nœud est arrêté, la résolution `riz-goler.fr` échoue sur tous les postes.
