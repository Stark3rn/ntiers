# ELK et sécurité : exploitation

Services déployés par `src/kubernetes/helmfiles/{elk,security}` (cf. [README Kubernetes](../src/kubernetes/README.md#elk-stack)). Les noms `*.riz-goler.fr` sont résolus par BIND ([dns.md](dns.md)). Sauf `kiba`, ce sont des ClusterIP : joignables depuis les pods et les nœuds du cluster.

## Mots de passe

```bash
kubectl -n elk get secret elastic-credentials -o jsonpath='{.data.ELASTIC_PASSWORD}' | base64 -d; echo
kubectl -n security get secret wazuh-credentials -o jsonpath='{.data.API_PASSWORD}' | base64 -d; echo
kubectl -n security get secret trivy-token -o jsonpath='{.data.TRIVY_TOKEN}' | base64 -d; echo
```

## Vérifications

```bash
kubectl get pods -n elk; kubectl get pods -n security
kubectl -n elk logs deploy/logstash -c es-setup     # doit finir par "OK"
kubectl -n elk logs deploy/kibana -c es-setup       # doit finir par "OK"
kubectl -n security exec wazuh-manager-0 -c wazuh-manager -- /var/ossec/bin/agent_control -l
kubectl -n elk get ds filebeat                      # un pod filebeat par nœud, tous prêts
kubectl -n elk logs deploy/kibana -c data-views     # "data view ... : OK" puis "dashboard wazuh : OK"
```

### Dashboard Wazuh dans Kibana

https://kiba.riz-goler.fr/ > Analytics > Dashboards > **Wazuh - Alertes de sécurité** (lien direct : `https://kiba.riz-goler.fr/app/dashboards#/view/riz-wazuh-dashboard`). Il est importé automatiquement au démarrage de Kibana (sidecar `data-views`, ids fixes) : rien à recréer après une réinstallation.

Contenu (24 h par défaut, rafraîchi chaque minute) : nombre d'alertes, alertes moyennes (niveau 7-11) et critiques (12+), agents actifs, histogramme par niveau, groupes de règles, tactiques MITRE ATT&CK, alertes par agent, règles les plus déclenchées et dernières alertes. Cliquer sur une valeur filtre tout le dashboard.

Le dashboard est généré par [`scripts/kibana-wazuh-dashboard.py`](../src/kubernetes/scripts/kibana-wazuh-dashboard.py) : le modifier, régénérer `charts/kibana/files/dashboards/wazuh.ndjson`, puis `helmfile -f helmfiles/elk/kibana/helmfile.yaml apply`. Une modification faite à la main dans Kibana est écrasée au prochain redémarrage du pod : la dupliquer (*Duplicate*) pour la garder.

Les champs utilisés (`rule.*`, `agent.*`, `location`) sont déclarés par l'index template `riz-wazuh` (posé par Logstash) : un panneau dont le champ n'a encore jamais été vu (ex. MITRE) reste vide au lieu d'afficher une erreur, à partir de l'index du lendemain du déploiement.

### Logs des pods dans Kibana

Discover > data view **Logs des pods (k8s)** (`riz-k8s-*`). Filtres utiles :

| Besoin | Requête KQL |
|:-------|:------------|
| Un namespace | `kubernetes.namespace : "core-web"` |
| Un déploiement | `kubernetes.deployment.name : "php-fpm"` |
| Un nœud | `kubernetes.node.name : "kbs"` |
| Les erreurs | `message : (error or exception or fatal)` |
| La sortie d'erreur seule | `stream : "stderr"` |

Ajouter la colonne `kubernetes.pod.name` pour savoir quel réplica a écrit la ligne. Rétention : 7 jours.

Vérifier la chaîne de bout en bout :

```bash
curl -sk https://web.riz-goler.fr/?probe=test-logs >/dev/null
# quelques secondes plus tard, dans Discover (riz-k8s-*) : message : "probe=test-logs"
```

Si des logs de pods arrivent dans `riz-beats-*` au lieu de `riz-k8s-*`, filebeat a parlé à un ancien pod Logstash (pipeline précédent) pendant un déploiement : le helmfile de Logstash attend désormais son nouveau pod (`wait: true`).

## Raccorder une machine

### Logs (Filebeat 8.x)

```yaml
# /etc/filebeat/filebeat.yml
filebeat.inputs:
  - type: filestream
    id: logs
    paths: [/var/log/syslog, /var/log/nginx/*.log]
    fields: { machine: kube }
    fields_under_root: true
output.logstash:
  hosts: ["log.riz-goler.fr:5044"]
```

Garder la même version que la stack (8.15.3).

### Syslog (rsyslog)

```conf
# /etc/rsyslog.d/90-riz.conf   (TCP = @@, UDP = @)
*.* @@log.riz-goler.fr:5514
```

Puis `sudo systemctl restart rsyslog`. Les événements arrivent dans `riz-syslog-*`.

### Agent Wazuh

Après ajout du dépôt Wazuh 4.9 :

```bash
WAZUH_MANAGER="wzh.riz-goler.fr" sudo -E apt-get install wazuh-agent
sudo systemctl enable --now wazuh-agent
```

Les alertes arrivent dans `riz-wazuh-*`.

### Client Trivy

```bash
export TRIVY_TOKEN=<token>
trivy image --server http://trivy.riz-goler.fr:4954 mon-image:tag
```

Le CronJob `trivy-scan` (03:00) scanne `scan.images` de `values/security/trivy/values.yaml`. Rapports dans `riz-trivy-*`. Lancer un scan tout de suite : `kubectl -n security create job --from=cronjob/trivy-scan trivy-scan-manuel`.

### Certificats StepCA

```bash
kubectl -n security exec stepca-0 -- step certificate fingerprint certs/root_ca.crt
kubectl -n security exec stepca-0 -- cat certs/root_ca.crt > root_ca.crt
step ca bootstrap --ca-url https://ca.riz-goler.fr:9000 --fingerprint <EMPREINTE> --install
```

ACME : `https://ca.riz-goler.fr:9000/acme/acme/directory` (provisioner `acme`).

## Exploitation

- Mise à jour : changer le tag d'image dans le `values.yaml`, puis `helmfile -f helmfiles/<catégorie>/<service>/helmfile.yaml apply`. Garder la même version pour ES, Logstash, Kibana et Filebeat.
- Sauvegardes : PVC `data-elasticsearch-0`, `data-wazuh-manager-0`, `data-stepca-0`, et **impérativement** le Secret `stepca-secrets`.
- Rétention : créer une politique ILM dans Kibana pour supprimer `riz-*` après N jours.
- Les entrées beats/syslog ne sont pas authentifiées : n'exposer Logstash qu'au cluster et au tailnet.
