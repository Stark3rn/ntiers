# Configuration du cluster k3s

Les trois machines sont dans des réseaux différents (Wi‑Fi domestique, VM...) et ne se joignent que par **Tailscale**. Toute la communication du cluster doit donc passer par l'interface `tailscale0`. Sans cela, le cluster semble fonctionner mais les pods de nœuds différents ne se parlent pas.

> Rôles et IP : voir [infra.md](infra.md).

## Règle d'or

Sur **chaque** nœud (master et workers), `/etc/rancher/k3s/config.yaml` doit contenir :

```yaml
node-ip: <IP Tailscale du nœud>        # tailscale ip -4
flannel-iface: tailscale0
```

- `node-ip` : l'IP annoncée au cluster. C'est elle que le master utilise pour joindre le kubelet (port 10250) du nœud.
- `flannel-iface` : l'interface sur laquelle Flannel monte son tunnel VXLAN (UDP 8472) entre les pods.

Le fichier est lu par `k3s` (master) et `k3s-agent` (workers). Il doit exister **avant** la première installation ; sinon, le fichier + redémarrage du service suffisent.

## Installation

Prérequis : Tailscale connecté (`tailscale status`) et activé au boot (`systemctl is-enabled tailscaled`).

### Master (`kube`)

```bash
sudo mkdir -p /etc/rancher/k3s
printf 'node-ip: %s\nflannel-iface: tailscale0\n' "$(tailscale ip -4)" | sudo tee /etc/rancher/k3s/config.yaml
curl -sfL https://get.k3s.io | sh -
sudo cat /var/lib/rancher/k3s/server/node-token     # token pour les workers
```

### Workers (`ntiers-lilian`, `kbs`)

```bash
sudo mkdir -p /etc/rancher/k3s
printf 'node-ip: %s\nflannel-iface: tailscale0\n' "$(tailscale ip -4)" | sudo tee /etc/rancher/k3s/config.yaml
curl -sfL https://get.k3s.io | K3S_URL=https://100.117.159.127:6443 K3S_TOKEN=<token> sh -
```

`K3S_URL` pointe sur l'IP Tailscale du master.

**Même version de k3s partout.** Un worker ne doit jamais être plus récent que le master (kubelet plus récent que l'API server : non supporté, erreurs `podcertificaterequests ... forbidden` dans `journalctl -u k3s-agent`). `curl | sh` installe la dernière version : fixer `INSTALL_K3S_VERSION` sur toutes les machines (version actuelle du master : `v1.37.3+k3s1`).

**Lier k3s à Tailscale.** [`config-ubuntu.sh`](../src/config-ubuntu.sh) (ou le playbook Ansible) pose un drop-in systemd `PartOf=tailscaled.service` sur `k3s` et `k3s-agent` : voir « Flannel après un redémarrage de Tailscale » ci-dessous.

### Corriger un nœud déjà installé

```bash
# master
sudo systemctl restart k3s
# worker
sudo systemctl restart k3s-agent
```

Puis supprimer les pods qui se sont bloqués pendant la coupure (voir « Pièges »).

## Vérifications

```bash
kubectl get nodes -o wide        # INTERNAL-IP en 100.x pour TOUS les nœuds
ip -d link show flannel.1        # "local 100.x.x.x dev tailscale0"
kubectl logs -n <ns> <pod>       # doit marcher sur un pod de chaque nœud
```

## AppArmor : signaux bloqués dans les conteneurs

Sur les nœuds au noyau Ubuntu récent (`kube` en 7.0.0-42, `kbs` en 7.0.0-43), le profil AppArmor `cri-containerd.apparmor.d` **interdit à un conteneur d'envoyer un signal à ses propres processus** (`kill: Permission denied`, même en root). `ntiers-lilian` (7.0.0-30) n'est pas touché... jusqu'à sa prochaine mise à jour du noyau. Constaté le 06/12/2026 ; la mise à jour de k3s (v1.37.3, containerd 2.3.7) **ne corrige pas** le problème : c'est le noyau qui compte, pas la version de k3s.

Test sur un nœud :

```bash
kubectl run t --rm -it --restart=Never --image=busybox:1.36 --overrides='{"spec":{"nodeName":"kube"}}' -- sh -c 'sleep 9 & kill $! && echo OK'
```

Conséquence : un logiciel qui arrête ou recharge ses processus fils par signal échoue. Cas connus :

- l'init Bitnami de **MongoDB**, qui ne peut pas stopper son `mongod` temporaire, donc le replicaset n'est jamais initialisé. Contournement : `appArmorProfile: Unconfined` (voir [`values/storage/mongodb/values.yaml`](../src/kubernetes/values/storage/mongodb/values.yaml)) ;
- **rsyslog dans Postfix** (`could not open config file '/tmp/rsyslog.conf': Permission denied`) : Postfix tourne alors sans journal. `Unconfined` ne règle **pas** ce cas : le processus non confiné bascule sur le profil AppArmor `rsyslogd` de l'hôte, qui refuse aussi le fichier. Solution retenue : Postfix écrit son journal directement sur la sortie standard (`POSTFIX_maillog_file=/dev/stdout` dans [`charts/postfix`](../src/kubernetes/charts/postfix/templates/deployment.yaml)), sans rsyslog ; l'erreur rsyslog au démarrage est sans conséquence. À appliquer à tout pod qui présente ce symptôme, en attendant un correctif du profil côté Ubuntu ou containerd.

Les workers doivent aussi rester à la même version de k3s que le master (`ntiers-lilian` est encore en v1.37.2+k3s1).

## Horloges des nœuds

Les certificats (webhook cert-manager, StepCA, ACME) sont datés par le nœud qui les émet et vérifiés par un autre : **un nœud en retard voit les certificats des autres « pas encore valides »**. Constaté le 06/12/2026 : `kube` avait 16 min 30 de retard, d'où `x509: certificate has expired or is not yet valid: current time ... is before ...` à l'installation de cert-manager (job `cert-manager-startupapicheck` en erreur) et des `<invalid> ago` dans `kubectl get events`.

Comparer les horloges :

```bash
for n in kube kbs ntiers-lilian; do kubectl run clk-$n --rm -i --restart=Never --image=busybox:1.36 \
  --overrides="{\"spec\":{\"nodeName\":\"$n\"}}" --command -- date -u +%T; done; date -u +%T
```

Corriger sur le nœud en écart (NTP via systemd-timesyncd, déjà le défaut sur Ubuntu) :

```bash
sudo timedatectl set-ntp true
sudo systemctl restart systemd-timesyncd
timedatectl            # "System clock synchronized: yes"
```

Si la synchronisation ne se fait pas (UDP 123 bloqué par le réseau), le noter ici : il faudra un serveur NTP joignable par le tailnet.

## Nœud sans client NFS

Tout nœud doit avoir passé [`config-ubuntu.sh`](../src/config-ubuntu.sh) (ou le playbook Ansible) **avant** de rejoindre le cluster : il installe notamment `nfs-common`, sans lequel le kubelet ne peut pas monter les volumes NFS (Apache statique, php-fpm). Symptôme : pod bloqué en `Init:0/1` ou `ContainerCreating`, avec dans `kubectl describe pod` :

```
MountVolume.SetUp failed ... mount: ... bad option; ... you might need a /sbin/mount.<type> helper program.
```

Constaté le 06/12/2026 sur `kbs` et `kube` (corrigé en installant `nfs-common`). Dépannage rapide si un nœud n'est pas encore prêt : les charts `php-fpm` et `apache-static` acceptent une valeur `affinity` pour l'exclure temporairement.

## Release en échec que `helmfile apply` ne retente pas

Si la première installation d'une release échoue (webhook indisponible, délai dépassé...), Helm l'enregistre en `failed` avec le manifeste voulu. Au `helmfile apply` suivant, helm-diff ne voit aucune différence et **la release n'est pas réappliquée**, sans message d'erreur. Repérer avec `helm list -A --failed`, puis forcer :

```bash
helmfile -f src/kubernetes/helmfiles/<catégorie>/<service>/helmfile.yaml sync
```

## StatefulSet bloqué sur un pod jamais prêt

Avec la stratégie `RollingUpdate` par défaut, un StatefulSet **ne remplace pas un pod qui n'a jamais été prêt** : après un `helmfile apply` qui corrige un pod défaillant, le pod reste sur l'ancienne révision et l'apply attend jusqu'au délai (`wait: true`). Comparer `kubectl get sts <nom> -o jsonpath='{.status.updateRevision}'` et le label `controller-revision-hash` du pod ; s'ils diffèrent, supprimer le pod (`kubectl delete pod <nom>-0`) : il est recréé dans la bonne révision.

## Symptômes d'un réseau inter-nœuds cassé

| Symptôme | Explication |
|:---------|:------------|
| `kubectl logs` / `exec` : `502 Bad Gateway` en visant `192.168.x.x:10250` | Le master joint le kubelet par l'IP LAN du worker au lieu de l'IP Tailscale |
| `flannel.1` avec `local 192.168.x.x dev wlp1s0` | Flannel a choisi l'interface Wi‑Fi : le tunnel VXLAN ne traverse pas Internet |
| Pods `0/1` en `Running`, probes en `timed out`, DNS interne qui expire | Le pod ne peut pas joindre CoreDNS ou un pair situé sur un autre nœud |
| Seuls les pods qui n'ont besoin que de leur propre nœud fonctionnent | Idem |
| `ip route \| grep 10.42` sur un nœud ne montre que son propre sous-réseau, `bridge fdb show dev flannel.1` est vide | Flannel a recréé `flannel.1` sans reprogrammer les pairs (voir « Pièges ») |
| `ImagePullBackOff` sur un seul nœud : `lookup registry-1.docker.io: Try again` | Le DNS de l'hôte est capturé par un hostPort 53 (BIND sans `hostPort.hostIP`) |

## Release k3s `gateway-api-crd` en échec en boucle

`helm list -A --failed` montre `kube-system/gateway-api-crd` en `failed`, avec des centaines de révisions (`invalid client update option(s): forceConflicts enabled when serverSideApply disabled`). C'est le contrôleur Helm **intégré à k3s** (pas nos helmfiles) qui retente toutes les ~10 s depuis la montée de version de `kube` en v1.37.3 : sa commande `helm upgrade` combine deux options incompatibles. Sans effet sur le projet : les CRD Gateway API v1.6.1 restent installées, et Helm ne garde que les 10 dernières révisions. Correctif à faire sur `kube` (pas d'accès depuis les postes) : mettre k3s à jour dès qu'une version corrige ce contrôleur.

