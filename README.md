# ntiers

Projet d'infrastructure n-tiers réalisé par **Alain**, **Celestin** et **Lilian**.

Ce dépôt contient toute la documentation et la configuration du projet : un cluster Kubernetes ([k3s](https://k3s.io/)) réparti sur trois machines reliées par [Tailscale](https://tailscale.com/), qui héberge les services exposés sous le domaine `riz-goler.fr`. Les pages sont servies en HTTPS (certificats de la CA interne StepCA) et tout le trafic entre services est chiffré en mTLS (Linkerd).

## Arborescence

```
.
├── docs/         # Documentation : infrastructure, répartition des tâches, runbooks, diagrammes
└── src/
    ├── config-ubuntu.sh   # Configuration post-install d'une machine (exécution locale)
    ├── ansible/           # Équivalent Ansible de config-ubuntu.sh (exécution à distance)
    ├── kubernetes/        # Charts, helmfiles + values.yaml de chaque service du cluster
    └── standalone/alain/  # Test autonome (VM seule) des services d'Alain
```

## Documentation

| Document                                              | Contenu                                                  |
|:------------------------------------------------------|:---------------------------------------------------------|
| [infra.md](docs/infra.md)                             | Machines, système, réseau, cluster et services           |
| [k3s-cluster.md](docs/k3s-cluster.md)                 | Installation k3s sur Tailscale, vérifications, dépannage |
| [dns.md](docs/dns.md)                                 | Carte nom de domaine -> IP, règles de résolution          |
| [acces-postes.md](docs/acces-postes.md)               | Utiliser le DNS du cluster depuis un poste, pages des services |
| [elk-securite.md](docs/elk-securite.md)               | ELK, Trivy, Wazuh, StepCA : mots de passe, agents, exploitation |
| [securite-reseau.md](docs/securite-reseau.md)         | HTTPS (StepCA, cert-manager) et mTLS entre services (Linkerd) |
| [repartition_taches.md](docs/repartition_taches.md)   | Qui configure quel service                               |
| [diagrams/](docs/diagrams/)                           | Schémas matériel et services V2 (sources `.drawio` + `.svg`, V1 archivée) |

## Équipe

| Membre   | Machine                  | Hostname        |
|:---------|:-------------------------|:----------------|
| Alain    | HP Victus Laptop (VM)    | `kbs`           |
| Celestin | Lenovo Thinkpad P50 (VM) | `kube`          |
| Lilian   | HP Laptop                | `ntiers-lilian` |
