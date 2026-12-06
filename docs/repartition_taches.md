# Repartition des tâches

## Configuration des services

| Catégorie            | Service        | Sous-domaine | Personne |
|:--------------------:|:--------------:|:------------:|:--------:|
| DNS Server           | Bind           | -            | Celestin |
| Entry Point          | Apache LB      | alb.*        | Alain    |
| Frontal cache        | Varnish        | vrn.*        | Alain    |
| Frontal cache        | Squid          | sqd.*        | Alain    |
| Static Web Server    | Apache         | nfs.*        | Lilian   |
| Static Web Server    | Serveur NFS (site statique, memes) | nfsd.* | Lilian |
| Core Web Application | Nginx LB       | nlb.*        | Lilian   |
| Core Web Application | PHP Web App (PHP-FPM, blagues, memes) | web.*, php.* | Lilian   |
| OIDC                 | Keycloak       | kclk.*       | Alain    |
| OIDC                 | Django captcha | captcha.*    | Alain    |
| Storage              | HAProxy Redis  | hap-redis.*  | Lilian   |
| Storage              | HAProxy MongoDB | hap-mongo.* | Lilian   |
| Storage              | Redis          | rd.*         | Lilian   |
| Storage              | MongoDB        | mdb.*        | Lilian   |
| Mail Service         | Postfix        | post.*       | Alain    |
| Mail Service         | MailHog        | mhg.*        | Alain    |
| ELK Stack            | Filebeat (logs de tous les pods) | - | Celestin |
| ELK Stack            | Logstash       | log.*        | Celestin |
| ELK Stack            | Elasticsearch  | elastic.*    | Celestin |
| ELK Stack            | Kibana         | kiba.*       | Celestin |
| Sécurité             | Trivy          | trivy.*      | Celestin |
| Sécurité             | Wazuh          | wzh.*        | Celestin |
| Sécurité             | StepCA         | ca.*         | Celestin |
| Sécurité             | cert-manager (certificats HTTPS) | - | Celestin |
| Service mesh         | Linkerd (mTLS entre services) | - | Celestin |
| Ingress              | Traefik (k3s, HTTPS) | web.*, nfs.*, alb.*, kiba.*, mhg.* | Celestin |
| Monitoring           | Uptime Kuma (non déployé) | up.* | Lilian   |

Fonctionnement des nouveaux services (HAProxy séparés, HTTPS, mTLS, memes, logs) : [infra.md](infra.md#services) et [securite-reseau.md](securite-reseau.md).
