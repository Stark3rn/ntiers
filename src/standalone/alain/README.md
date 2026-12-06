# Test autonome des services d'Alain (VM seule)

Déploie **mon périmètre** de [repartition_taches.md](../../../docs/repartition_taches.md) sur une VM Ubuntu avec un k3s mono-nœud, sans dépendre de Celestin ni de Lilian.

| Catégorie     | Service        | Nom                  | ClusterIP     | Namespace        |
|:--------------|:---------------|:---------------------|:--------------|:-----------------|
| Entry Point   | Apache LB      | `apache-lb.riz-goler.fr` | 10.43.100.10  | `entry-point`    |
| Frontal cache | Varnish        | `vrn.riz-goler.fr`   | 10.43.100.11  | `frontal-cache`  |
| Frontal cache | Squid          | `sqd.riz-goler.fr`   | 10.43.100.12  | `frontal-cache`  |
| OIDC          | Keycloak       | `kclk.riz-goler.fr`  | 10.43.100.13  | `oidc`           |
| OIDC          | Django captcha | `captcha.riz-goler.fr` | 10.43.100.14 | `oidc`          |
| Mail          | Postfix        | `post.riz-goler.fr`  | 10.43.100.15  | `mail`           |
| Mail          | MailHog        | `mailhog.riz-goler.fr` | 10.43.100.16  | `mail`           |

```
navigateur/curl --> Apache LB :80 -----+--> Varnish --+--> nginx-lb  (/, dynamique)
                                       |              +--> apache    (/about.html, /css/, /logo/)
                                       +--> Squid -----+--> Keycloak (/auth)
                                                       +--> captcha  (/captcha)
Postfix --(relais SMTP)--> MailHog
```

## Lancer

```bash
git clone https://github.com/Stark3rn/ntiers && cd ntiers/src/standalone/alain
sudo ./install.sh     # ~5-10 min : k3s, helm, helmfile, BIND, doublures, 7 services
./smoke-test.sh       # doit finir par "TOUT EST OK"
```

`install.sh` peut être relancé sans risque. Le test autonome ajoute :

- **BIND du dépôt** (chart et zone réels, sans hostPort 53) : les noms `*.riz-goler.fr` sont donc vraiment résolus par BIND, comme dans le cluster, et la zone (mes 7 enregistrements) est testée.
- **Deux doublures** (`standin` ns) de `nginx-lb` et `apache` (services de Lilian), sur leurs ClusterIP réelles `10.43.96.37` et `10.43.189.143`. Elles ne répondent qu'un texte (`standin-nlb`, `standin-apache`).

## Tester à la main

```bash
IP=$(hostname -I | awk '{print $1}')
kubectl -n entry-point port-forward svc/apache-lb 18080:80 &   # pas de NodePort : HTTPS via Traefik dans le cluster
curl -i http://127.0.0.1:18080/                       # Varnish -> nlb      (en-tête X-Cache: MISS/HIT)
curl -i http://127.0.0.1:18080/about.html             # Varnish -> apache
curl    http://127.0.0.1:18080/auth/realms/master     # Squid -> Keycloak
curl    http://127.0.0.1:18080/captcha/api/new        # captcha (JSON)
# Navigateur (sur la VM) : http://127.0.0.1:18080/captcha/  et  /auth/  (admin / changeme-keycloak)
kubectl -n mail port-forward --address 0.0.0.0 svc/mailhog 8025:8025   # interface MailHog : http://<IP>:8025
kubectl get pods -A
```

## Après : brancher sur Tailscale / le vrai cluster

1. Ne plus utiliser `install.sh` (k3s mono-nœud, BIND local, doublures) : suivre [k3s-cluster.md](../../../docs/k3s-cluster.md) (`node-ip` + `flannel-iface: tailscale0`, agent avec `K3S_URL` du master).
2. Depuis le master (ou un poste avec le kubeconfig) : `helmfile -f src/kubernetes/helmfiles/helmfile.yaml apply`, ou seulement `helmfile -f src/standalone/alain/helmfile.alain.yaml sync`.
3. Appliquer la zone mise à jour de BIND : `helmfile -f src/kubernetes/helmfiles/dns/bind/helmfile.yaml apply` (serial `2026120602`).
4. Les vrais `nginx-lb` et `apache` de Lilian remplacent les doublures (mêmes IP/noms).

Nettoyage : `sudo ./uninstall.sh` (`--k3s` pour retirer aussi k3s).

## Points à connaître

- **Noms publics et internes** : dans le vrai cluster, `alb.riz-goler.fr` et `mhg.riz-goler.fr` pointent sur Traefik (IP Tailscale des nœuds, Ingress), pour les postes ([acces-postes.md](../../../docs/acces-postes.md)). Les ClusterIP s'appellent `apache-lb` et `mailhog`. Sur la VM de test, ces deux noms publics ne mènent donc pas à la VM : passer par le `port-forward` de `apache-lb` comme ci-dessus.
- **Keycloak** : `start-dev`, base H2 sur PVC (survit aux redémarrages), servi sous `/auth`. Mot de passe admin `changeme-keycloak` dans `values/oidc/keycloak/values.yaml` : à changer.
- **Captcha** : le code est dans le chart (`charts/captcha/files/captcha_app.py`), exécuté sur l'image `python:3.12-slim`. `pip install` au démarrage : le pod met 1-2 min à être prêt et a besoin d'accéder à PyPI.
- **Postfix** : image `boky/postfix` (la `juanluisbaptiste/postfix` du premier script exige un compte SMTP et ne sait pas relayer vers MailHog sans authentification).
- Versions d'images épinglées : httpd 2.4-alpine, varnish 7.6, keycloak 26.0.7, mailhog v1.0.1. `ubuntu/squid` et `boky/postfix` sont en `latest`.

## Dépannage

| Symptôme | Piste |
|:--|:--|
| Pod `Init:0/1` | `kubectl logs <pod> -c wait-dns` : un nom ne résout pas -> `kubectl -n dns logs deploy/bind`, puis `kubectl -n kube-system rollout restart deploy/coredns` |
| `ImagePullBackOff` | `kubectl describe pod`, puis `sudo k3s crictl pull <image>` (DNS/proxy de la VM) |
| Keycloak `OOMKilled` | Augmenter `resources.limits.memory` (1 Gi par défaut) |
| Squid `CrashLoopBackOff` | `kubectl -n frontal-cache logs deploy/squid` (erreur de `squid.conf`) |
| `port-forward` refusé | Pod apache-lb pas prêt : `kubectl -n entry-point get pods` |
