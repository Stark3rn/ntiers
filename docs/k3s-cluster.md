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

**Même version de k3s partout.** Un worker ne doit jamais être plus récent que le master (kubelet plus récent que l'API server : non supporté, erreurs `podcertificaterequests ... forbidden` dans `journalctl -u k3s-agent`). `curl | sh` installe la dernière version : fixer `INSTALL_K3S_VERSION` sur toutes les machines (version actuelle des workers : `v1.37.2+k3s1`).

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

## Actions en attente sur `kube` (master)

Constatées le 06/12/2026, non faites faute d'accès à la machine :

1. **Mettre k3s à jour** à la version des workers : `curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION=v1.37.2+k3s1 sh -`. Le master est en `v1.36.5+k3s1` (containerd 2.3.4), les workers en `v1.37.2`. Sur Ubuntu 26.04 (AppArmor 5), le profil `cri-containerd.apparmor.d` de cette version **interdit à un conteneur d'envoyer un signal à ses propres processus** (`kill: Permission denied`, même en root). Test : `kubectl run t --rm -it --restart=Never --image=busybox:1.36 --overrides='{"spec":{"nodeName":"kube"}}' -- sh -c 'sleep 9 & kill $! && echo OK'`.
2. Une fois `OK` obtenu, **retirer le contournement** `appArmorProfile: Unconfined` de [`values/storage/mongodb/values.yaml`](../src/kubernetes/values/storage/mongodb/values.yaml) et réappliquer son helmfile.
3. Poser le drop-in Tailscale (relancer `config-ubuntu.sh` ou le playbook Ansible).

## Symptômes d'un réseau inter-nœuds cassé

| Symptôme | Explication |
|:---------|:------------|
| `kubectl logs` / `exec` : `502 Bad Gateway` en visant `192.168.x.x:10250` | Le master joint le kubelet par l'IP LAN du worker au lieu de l'IP Tailscale |
| `flannel.1` avec `local 192.168.x.x dev wlp1s0` | Flannel a choisi l'interface Wi‑Fi : le tunnel VXLAN ne traverse pas Internet |
| Pods `0/1` en `Running`, probes en `timed out`, DNS interne qui expire | Le pod ne peut pas joindre CoreDNS ou un pair situé sur un autre nœud |
| Seuls les pods qui n'ont besoin que de leur propre nœud fonctionnent | Idem |
| `ip route \| grep 10.42` sur un nœud ne montre que son propre sous-réseau, `bridge fdb show dev flannel.1` est vide | Flannel a recréé `flannel.1` sans reprogrammer les pairs (voir « Pièges ») |
| `ImagePullBackOff` sur un seul nœud : `lookup registry-1.docker.io: Try again` | Le DNS de l'hôte est capturé par un hostPort 53 (BIND sans `hostPort.hostIP`) |
