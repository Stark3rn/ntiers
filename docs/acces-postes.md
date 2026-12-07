# Accéder aux services depuis un poste

Les pages des services sont servies sous `*.riz-goler.fr`. Ce domaine n'existe pas sur Internet : il est résolu par le **BIND du cluster** ([dns.md](dns.md)), joignable sur l'IP Tailscale du nœud `kube`, `100.117.159.127`, port 53. Il faut donc :

1. que le poste soit **connecté au tailnet** (`tailscale status`) ;
2. qu'il envoie les requêtes DNS `riz-goler.fr` à ce BIND (méthodes ci-dessous).

## Pages accessibles

| Adresse                                         | Service                              | Identifiants                                     |
|:------------------------------------------------|:-------------------------------------|:-------------------------------------------------|
| https://alb.riz-goler.fr/                       | **Point d'entrée** : Apache LB -> Varnish -> site Riz-Goler | -                         |
| https://alb.riz-goler.fr/auth/admin/            | Console Keycloak (Apache LB -> Squid) | `admin` / `admin.password` de `values/oidc/keycloak` |
| https://alb.riz-goler.fr/captcha/               | Captcha (Apache LB -> Squid)         | -                                                |
| https://web.riz-goler.fr/                       | Site Riz-Goler (nginx-lb, sans cache) : blagues, memes (envoi protégé par captcha) | -                                      |
| https://nfs.riz-goler.fr/about.html             | Site statique (Apache / NFS), memes envoyés sous `/memes/` | -                          |
| https://kiba.riz-goler.fr/                      | Kibana (logs, alertes Wazuh, rapports Trivy) ; dashboard **Wazuh - Alertes de sécurité** | `elastic` / cf. [elk-securite.md](elk-securite.md#mots-de-passe) |
| https://mhg.riz-goler.fr/                       | MailHog : mails relayés par Postfix  | -                                                |

Ces noms pointent sur les IP Tailscale des nœuds, où Traefik (ports 80 et 443) route selon le nom demandé. Toutes les pages sont en **HTTPS** (certificats StepCA, voir plus bas) ; les adresses `http://` redirigent vers `https://`. Entre les services, le trafic est aussi chiffré (mTLS Linkerd) : [securite-reseau.md](securite-reseau.md). **Il faut utiliser le nom, pas l'IP** : `http://100.117.159.127/` répond 404. Aucun service n'est exposé en HTTP direct sur les nœuds (plus de NodePort) : tout passe par Traefik.

Les autres noms de la zone (`php`, `hap-mongo`, `log`, `kclk`, `mailhog`...) se résolvent aussi, mais vers des **ClusterIP** (`10.43.x.x`), joignables seulement depuis les pods et les nœuds : pas depuis un poste.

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

## HTTPS : faire confiance à la CA du cluster

Les certificats de toutes les pages (`web`, `nfs`, `alb`, `kiba`, `mhg`) sont signés par **StepCA**, la CA interne du cluster (« Riz Goler CA »), via cert-manager (ACME). Le navigateur doit connaître sa racine, sinon il affiche une alerte sur la page et **bloque sans prévenir les ressources de `nfs`** (CSS, logos, memes) chargées par `web` (`NS_ERROR_...` / `ERR_CERT_AUTHORITY_INVALID` dans l'onglet réseau). Accepter l'alerte de `web` ne suffit pas.

Récupérer la racine (publiée par StepCA dans un ConfigMap) depuis un poste qui a `kubectl` :

```bash
kubectl get configmap -n security stepca-root -o jsonpath='{.data.ca\.crt}' > riz-goler-ca.crt
openssl x509 -in riz-goler-ca.crt -noout -subject     # O=Riz Goler CA, CN=Riz Goler CA Root CA
```

Puis l'installer :

| Système | Commande |
|:--------|:---------|
| Arch Linux | `sudo trust anchor --store riz-goler-ca.crt` (Firefox et Chromium utilisent ce magasin) |
| Debian / Ubuntu | `sudo cp riz-goler-ca.crt /usr/local/share/ca-certificates/ && sudo update-ca-certificates` ; Firefox : Paramètres > Certificats > Importer (« identifier des sites web ») |
| macOS | `sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain riz-goler-ca.crt` |
| Windows (PowerShell admin) | `Import-Certificate -FilePath riz-goler-ca.crt -CertStoreLocation Cert:\LocalMachine\Root` |

Redémarrer le navigateur ensuite. La racine ne change que si le volume de StepCA est recréé (il faudrait alors la réimporter).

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
curl -I http://alb.riz-goler.fr/           # 301 vers https://
curl -I --cacert riz-goler-ca.crt https://web.riz-goler.fr/   # HTTP/2 200 (certificat vérifié)
```

| Symptôme | Cause probable |
|:---------|:---------------|
| `dig @100.117.159.127` répond, mais `resolvectl query` échoue | La méthode 1 ou 2 n'est pas en place (ou `--accept-dns=false`) |
| `dig @100.117.159.127` ne répond pas | Poste hors du tailnet, nœud `kube` éteint, ou pod BIND arrêté (`kubectl get pods -n dns`) |
| Alerte de certificat, ou CSS/images de `nfs` absents sur `web` | Racine StepCA pas installée sur le poste (section HTTPS) |
| La page répond 404 | Accès par IP au lieu du nom, ou le nom n'a pas d'Ingress (ClusterIP) |
| Délai d'attente sur une adresse `10.43.x.x` | Nom de service interne : non joignable depuis un poste (voir « Pages accessibles ») |

BIND ne tourne que sur `kube` (hostPort 53) : si ce nœud est arrêté, la résolution `riz-goler.fr` échoue sur tous les postes.
