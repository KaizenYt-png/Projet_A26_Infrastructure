# Captures d'écran — Volet DevSecOps & Cloud

Une capture par commande importante, rangée dans ce dossier sous le nom
`NN-description.png` (ex. `07-compose-ps.png`). La colonne « Explication »
est prête à être copiée sous la capture dans le guide d'exploitation.

## Avant de commencer

- **Invite visible** : chaque capture doit montrer `utilisateur@nom-vm:~$` pour
  prouver sur quelle VM la commande a été lancée. Renommer si besoin :
  `sudo hostnamectl set-hostname docker-host`.
- **Écran propre** : `clear` avant chaque commande, puis capturer la commande ET son résultat.
- **Horodatage** (optionnel mais apprécié) : lancer `date` juste avant la commande.
- **Ne jamais montrer de secret** : pas de `cat` sur `docker/secrets/*`,
  `/etc/edutech/backup.pass` ou une clé `.key`.
- Les commandes avec `sudo docker compose` se lancent dans `/opt/edutech/docker`
  (docker-host) ou `~/Projet_A26_Infrastructure/monitoring` (monitoring).

---

## A. Installation de Docker (docker-host et monitoring)

| # | VM | Commande | Explication |
|---|---|---|---|
| 01 | docker-host | `sudo ./scripts/install/install-docker.sh $USER` | Installation de Docker Engine et du plugin Compose depuis le dépôt officiel, puis déploiement d'une configuration durcie du démon. |
| 02 | docker-host | `docker --version && docker compose version` | Vérification des versions installées de Docker et de Docker Compose. |
| 03 | docker-host | `cat /etc/docker/daemon.json` | Configuration du démon : rotation des journaux (10 Mo × 3), `no-new-privileges` par défaut, communication inter-conteneurs désactivée sur le pont par défaut, stockage overlay2 (requis par cAdvisor). |
| 04 | docker-host | `sudo docker info \| grep -iE "storage driver\|live restore"` | Le démon utilise bien overlay2 et le « live restore » (les conteneurs survivent à un redémarrage du démon). |

## B. Secrets et certificats TLS

| # | VM | Commande | Explication |
|---|---|---|---|
| 05 | docker-host | `./scripts/install/generate-secrets.sh` puis `ls -la docker/secrets/` | Génération de mots de passe aléatoires de 32 caractères. Ils sont stockés en fichiers (Docker secrets), jamais dans le code ni en variable d'environnement en clair. |
| 06 | docker-host | `git check-ignore -v docker/secrets/db_admin_password docker/proxy/certs/edutech.key` | Preuve que les secrets et les clés privées sont exclus de Git par le `.gitignore`. |
| 07 | docker-host | `./scripts/install/generate-certs.sh` | Création d'une autorité de certification interne « EduTech Campus Root CA » et d'un certificat serveur signé par elle. |
| 08 | docker-host | `openssl x509 -in docker/proxy/certs/edutech.crt -noout -subject -issuer -dates -ext subjectAltName` | Le certificat couvre `portal.edutech.local`, `api.edutech.local` et l'IP DMZ, il est émis par notre CA et sa date d'expiration est visible. |

## C. Déploiement de la pile conteneurisée

| # | VM | Commande | Explication |
|---|---|---|---|
| 09 | docker-host | `sudo docker compose up -d --build` | Construction des images (portail, API) et démarrage de la pile multi-tiers : proxy, portail, API, base de données, cAdvisor. |
| 10 | docker-host | `sudo docker compose ps` | Les 5 conteneurs sont `Up (healthy)` : chaque service a un healthcheck qui vérifie qu'il répond réellement. |
| 11 | docker-host | `sudo docker network ls \| grep edutech` | Trois réseaux bridge distincts : `frontend` (proxy ↔ applications), `backend` (API ↔ base), `monitoring` (cAdvisor). |
| 12 | docker-host | `sudo docker network inspect edutech_backend --format '{{.Internal}}'` | Le réseau de la base est `internal: true` : il n'a aucune route vers l'extérieur. |
| 13 | docker-host | `sudo docker exec edutech-proxy nc -zw2 db 5432` | Le proxy ne peut même pas résoudre le nom `db` : la base de données n'est joignable que par l'API (cloisonnement). |
| 14 | docker-host | `sudo docker exec edutech-api id` et `sudo docker exec edutech-portal id` | Les conteneurs applicatifs tournent avec des utilisateurs non root (`api` UID 10001, `nginx` UID 101). |
| 15 | docker-host | `sudo docker exec edutech-db psql -U edutech_admin -d edutech -c "\du"` | L'API se connecte avec le rôle `edutech_app`, qui n'est pas superutilisateur (principe du moindre privilège). |
| 16 | docker-host | `sudo docker volume ls \| grep edutech` | Le volume nommé `edutech_db-data` conserve les données de la base même si le conteneur est supprimé. |

## D. Reverse proxy Nginx et TLS (depuis un poste client)

Le poste client doit avoir importé `ca.crt` et résoudre les noms (DNS ou `/etc/hosts`).

| # | VM | Commande | Explication |
|---|---|---|---|
| 17 | client (navigateur) | `https://portal.edutech.local` + clic sur le cadenas | Le portail s'affiche en HTTPS avec un certificat reconnu, et la liste des cours vient de l'API et de la base. |
| 18 | client | `curl -I http://portal.edutech.local` | Toute requête HTTP est redirigée vers HTTPS (code 301). |
| 19 | client | `curl -I https://portal.edutech.local` | Réponse en HTTP/2 avec les en-têtes de sécurité : HSTS, CSP, X-Frame-Options, X-Content-Type-Options, Referrer-Policy, Permissions-Policy. |
| 20 | client | `curl -s https://api.edutech.local/health` | Le point de santé de l'API confirme que la base de données répond. |
| 21 | client | `openssl s_client -connect portal.edutech.local:443 -tls1_1 </dev/null` | Le serveur refuse TLS 1.1 : seuls TLS 1.2 et 1.3 sont acceptés. |
| 22 | client | `openssl s_client -connect portal.edutech.local:443 -servername portal.edutech.local </dev/null 2>/dev/null \| grep -E "Protocol\|Cipher"` | La connexion négocie TLS 1.3 avec une suite de chiffrement moderne. |
| 23 | client | `curl -sk https://10.10.10.20/ -o /dev/null -w '%{http_code}\n'` | Un accès par IP brute ou par un nom inconnu est rejeté : Nginx ferme la connexion sans répondre (directive `return 444`, curl affiche `000`), ce qui limite les scans. |
| 24 | client | `for i in $(seq 60); do curl -s -o /dev/null -w '%{http_code}\n' https://api.edutech.local/api/info; done \| sort \| uniq -c` | Limitation de débit : au-delà de 10 requêtes/s (rafale de 20), Nginx répond 429 Too Many Requests. |

## E. Sauvegardes (PCA)

| # | VM | Commande | Explication |
|---|---|---|---|
| 25 | docker-host | `sudo ./scripts/backup/install-backup.sh` | Installation du plan de sauvegarde : scripts dans `/opt/edutech`, configuration et phrase de passe GPG protégées (600), tâches cron, rotation des journaux. |
| 26 | docker-host | `sudo cat /etc/cron.d/edutech-backup` | Planification : sauvegarde chaque jour à 02h30, test de restauration chaque dimanche, contrôle de santé toutes les 15 minutes. |
| 27 | docker-host | `sudo /opt/edutech/scripts/backup/backup.sh all` | Sauvegarde manuelle : dump PostgreSQL et archive du volume, compressés, chiffrés en AES-256, avec empreinte SHA-256. |
| 28 | docker-host | `sudo ls -lh /var/backups/edutech/` | Les archives `.gpg` et leurs empreintes `.sha256` ne sont lisibles que par root (`-rw-------`). |
| 29 | docker-host | `sudo file /var/backups/edutech/*_db-*.gpg` | Preuve du chiffrement : « PGP symmetric key encrypted data - AES with 256-bit key ». |
| 30 | docker-host | `sudo tail -n 15 /var/log/edutech/backup.log` | Journal d'audit horodaté de chaque sauvegarde (aussi envoyé dans syslog : `journalctl -t edutech-backup`). |
| 31 | docker-host | `sudo /opt/edutech/scripts/backup/test-restore.sh` | Test automatique : la dernière sauvegarde est restaurée dans un PostgreSQL jetable, isolé du réseau, et ses données sont vérifiées. |

## F. Restauration après incident (PRA) — simulation de panne

| # | VM | Commande | Explication |
|---|---|---|---|
| 32 | docker-host | `sudo docker exec edutech-db psql -U edutech_admin -d edutech -c "DROP TABLE courses;"` | Simulation d'un incident : suppression accidentelle de la table des cours. |
| 33 | client (navigateur) | recharger `https://portal.edutech.local` | Conséquence visible : le portail affiche « API indisponible ». |
| 34 | docker-host | `sudo /opt/edutech/scripts/backup/restore.sh list` | Liste des sauvegardes disponibles pour choisir le point de restauration. |
| 35 | docker-host | `sudo /opt/edutech/scripts/backup/restore.sh db /var/backups/edutech/<archive_db>.gpg` | Restauration : l'empreinte SHA-256 est vérifiée, l'opérateur confirme, puis la base est restaurée en une seule transaction. |
| 36 | client (navigateur) | recharger le portail | Service rétabli : les cours sont de retour. |
| 37 | docker-host | `sudo /opt/edutech/scripts/backup/restore.sh verify <copie_altérée>.gpg` | Une archive altérée est refusée avant toute modification (empreinte invalide). Pour la démo : copier une archive et son `.sha256`, puis modifier un octet. |

## G. Maintenance

| # | VM | Commande | Explication |
|---|---|---|---|
| 38 | docker-host | `sudo /opt/edutech/scripts/maintenance/healthcheck.sh` | Contrôle de santé : état des conteneurs, espace disque, expiration du certificat TLS, âge de la dernière sauvegarde. |
| 39 | docker-host | `cat /etc/logrotate.d/edutech` | Les journaux d'audit sont rotés chaque semaine, compressés et conservés 12 semaines. |

## H. Supervision (Prometheus / Grafana)

| # | VM | Commande | Explication |
|---|---|---|---|
| 40 | chaque VM (une capture suffit) | `sudo ./scripts/install/install-node-exporter.sh` puis `systemctl status node_exporter --no-pager` | Node Exporter tourne comme service systemd durci, sous un utilisateur dédié, sur le port 9100. |
| 41 | monitoring | `sudo docker compose up -d && sudo docker compose ps` | Démarrage de Prometheus et Grafana ; les deux sont `healthy`. |
| 42 | monitoring | `sudo docker compose ps --format '{{.Name}}  {{.Ports}}'` | Grafana et Prometheus ne sont publiés que sur 127.0.0.1 (`127.0.0.1:3000->3000`) : ils sont inaccessibles depuis le réseau (zéro confiance). |
| 43 | poste admin | `ssh -J admin@10.10.30.10 -L 3000:127.0.0.1:3000 -L 9090:127.0.0.1:9090 admin@10.10.30.30` | Accès administrateur uniquement par tunnel SSH, en passant par le bastion. |
| 44 | navigateur (tunnel) | `http://localhost:9090/targets` | Toutes les cibles (node_exporter des 6 VMs et cAdvisor) sont `UP`. |
| 45 | navigateur (tunnel) | `http://localhost:3000` → tableau de bord « EduTech — Santé de l'infrastructure » | Tableau de bord provisionné depuis Git : cibles en ligne, conteneurs actifs, âge de la sauvegarde, CPU / mémoire / disque / réseau par VM et par conteneur. |
| 46 | navigateur (tunnel) | Grafana → Alerting → Alert rules → dossier EduTech | Six alertes provisionnées : mémoire, disque, arrêt de conteneur, cible injoignable, sauvegarde trop ancienne, CPU. |

## I. Simulation de panne supervisée

| # | VM | Commande | Explication |
|---|---|---|---|
| 47 | docker-host | `sudo docker stop edutech-api` | Simulation d'une panne : arrêt du conteneur de l'API. |
| 48 | navigateur (tunnel) | Grafana, environ 2 minutes plus tard | L'alerte « Arrêt de conteneur applicatif » passe à **Firing** et le panneau « Conteneurs actifs » tombe à 3. |
| 49 | docker-host | `sudo docker start edutech-api` puis Grafana | Après le redémarrage, l'alerte repasse à **Normal** : la supervision détecte la panne et le rétablissement. |

## J. Traçabilité Git

| # | VM | Commande | Explication |
|---|---|---|---|
| 50 | poste de travail | `git log --oneline --graph --all -20` | Historique des branches `feat/*` et des commits suivant la convention Conventional Commits. |
| 51 | GitHub | page de la Pull Request `feat/devsecops-stack` | Revue croisée : la PR est relue et approuvée par le coéquipier avant la fusion dans `main`. |

---

**Pour la démonstration orale (livrable 3)** : enchaîner 32 → 36 (perte de données puis
restauration) et 47 → 49 (panne de conteneur détectée par Grafana). Ces deux séquences
couvrent la « simulation d'une panne » demandée.
