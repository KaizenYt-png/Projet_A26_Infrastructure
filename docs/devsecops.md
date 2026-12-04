# Volet DevSecOps & Cloud — Guide d'exploitation

Périmètre (Ingénieur DevSecOps & Cloud) : conteneurisation Docker Compose,
reverse proxy Nginx TLS, automatisation Bash, sauvegardes (PCA/PRA),
supervision Prometheus/Grafana.

| VM | IP | Ce qui y tourne |
|---|---|---|
| docker-host (DMZ) | 10.10.10.20 | `docker/` : proxy, portal, api, db, cAdvisor + sauvegardes |
| monitoring (Gestion) | 10.10.30.30 | `monitoring/` : Prometheus, Grafana |
| les 6 VMs | — | node_exporter (:9100) |

---

## 1. Architecture conteneurisée

```
 Internet ─► routeur (DNAT 80/443) ─► docker-host 10.10.10.20
                                        │
                     ┌──────────────────┴──────────── réseau "frontend" ──┐
                     │  proxy (nginx:1.27, seul exposé : 80/443)          │
                     │     ├─► portal  (nginx non privilégié :8080)        │
                     │     └─► api     (Flask/Gunicorn :5000, UID 10001)   │
                     └─────────────────────────────────────┬──────────────┘
                                                           │ réseau "backend" (internal: true)
                                                           └─► db (PostgreSQL 16, volume edutech_db-data)
```

| Mesure de sécurité | Où |
|---|---|
| Réseau `backend` en `internal: true` : la base n'a aucune route sortante et n'est joignable que par l'API | `docker/docker-compose.yml` |
| Seul le proxy publie des ports (80/443) | idem |
| Conteneurs non root (api, portal), `cap_drop: ALL`, `no-new-privileges`, systèmes de fichiers `read_only` | idem |
| Mots de passe en **Docker secrets** (fichiers hors git), jamais en variables d'environnement en clair | `docker/secrets/` |
| Rôle PostgreSQL applicatif sans privilège (pas superutilisateur) | `docker/app/db/init/01-init.sh` |
| Journaux des conteneurs limités (10 Mo × 3) | `docker/daemon.json` |
| Volume persistant pour la base | `edutech_db-data` |

### Reverse proxy Nginx

| Fonction | Configuration |
|---|---|
| Redirection HTTP → HTTPS (301) | `conf.d/edutech.conf` |
| TLS 1.2/1.3 uniquement, suites Mozilla « intermediate », pas de session tickets | `nginx.conf` |
| HTTP/2 | `http2 on;` |
| Hôtes virtuels `portal.edutech.local`, `api.edutech.local` | `conf.d/edutech.conf` |
| Hôte inconnu / accès par IP → connexion fermée (444) | serveur `default_server` |
| Rate limiting : 20 req/s (portail), 10 req/s (API) par IP → 429 | `limit_req_zone` |
| En-têtes : HSTS, CSP, X-Frame-Options, X-Content-Type-Options, Referrer-Policy, Permissions-Policy, COOP/CORP | `snippets/security-headers.conf` |
| Version masquée (`server_tokens off`) | `nginx.conf` |
| Certificats signés par une CA interne « EduTech Campus Root CA » (EC P-256) | `scripts/install/generate-certs.sh` |

---

## 2. Installation pas à pas

Prérequis : Debian 12 ou Ubuntu 22.04/24.04, dépôt cloné dans `~/Projet_A26_Infrastructure`.

### 2.1 docker-host (10.10.10.20)

```bash
cd ~/Projet_A26_Infrastructure
sudo ./scripts/install/install-docker.sh $USER       # Docker + daemon.json durci
sudo ./scripts/install/install-node-exporter.sh      # métriques système
./scripts/install/generate-secrets.sh                # mots de passe (docker/secrets/)
./scripts/install/generate-certs.sh                  # CA + certificat (docker/proxy/certs/)
cp docker/.env.example docker/.env                   # vérifier CADVISOR_BIND=10.10.10.20
sudo ./scripts/backup/install-backup.sh              # copie vers /opt/edutech, cron, logrotate
# install-backup.sh ne copie pas les secrets : on les place à la main
SRC=~/Projet_A26_Infrastructure/docker
# cp -r (pas -a) : les copies appartiennent à root, requis pour la clé TLS (600)
sudo cp -r $SRC/secrets $SRC/.env /opt/edutech/docker/
sudo cp -r $SRC/proxy/certs /opt/edutech/docker/proxy/
cd /opt/edutech/docker
# Prérequis : l'IP DMZ 10.10.10.20 doit être configurée (netplan), sinon cAdvisor ne démarre pas.
# /opt/edutech est réservé à root : utiliser sudo docker compose --project-directory /opt/edutech/docker ...
sudo docker compose up -d --build
sudo docker compose ps                               # tout doit être "healthy"
```

> ⚠️ `docker/daemon.json` désactive le *containerd snapshotter* (stockage par
> défaut de Docker 29+). Sans ça, cAdvisor ne voit aucun conteneur
> (« failed to identify the read-write layer ID »). Si Docker était déjà
> installé avant, relancer `install-docker.sh` puis reconstruire les images.

### 2.2 monitoring (10.10.30.30)

```bash
cd ~/Projet_A26_Infrastructure
sudo ./scripts/install/install-docker.sh $USER
sudo ./scripts/install/install-node-exporter.sh
./scripts/install/generate-secrets.sh                # crée monitoring/secrets/grafana_admin_password
cd monitoring && sudo docker compose up -d
```

Accès à Grafana (n'écoute que sur 127.0.0.1, accès par tunnel SSH via le bastion) :

```bash
ssh -J admin@10.10.30.10 -L 3000:127.0.0.1:3000 admin@10.10.30.30
# puis http://localhost:3000  — utilisateur admin, mot de passe :
cat ~/Projet_A26_Infrastructure/monitoring/secrets/grafana_admin_password
```

### 2.3 Les autres VMs

Sur routeur, bastion, dns-dhcp, ldap-samba : `sudo ./scripts/install/install-node-exporter.sh`
(VMs sans Internet : copier l'archive node_exporter via le bastion, voir l'en-tête du script).

### 2.4 Poste client

Importer `docker/proxy/certs/ca.crt` comme autorité de confiance, et résoudre
`portal.edutech.local` / `api.edutech.local` (DNS BIND9, sinon `/etc/hosts`).

---

## 3. Plan de sauvegarde (PCA)

| Quoi | Comment | Quand | Où |
|---|---|---|---|
| Base PostgreSQL | `pg_dump` format custom (cohérent à chaud) | tous les jours 02h30 | `/var/backups/edutech/*_db-*.dump.gz.gpg` |
| Volumes Docker | `tar` du volume, conteneur jetable sans réseau, lecture seule | tous les jours 02h30 | `*_vol-*.tar.gz.gpg` |
| Annuaire LDAP | `slapcat -n 0` (config) et `-n 1` (données) — **sur ldap-samba** | tous les jours 02h30 | `*_ldap-*.ldif.gz.gpg` |
| Test de restauration | restaure la dernière sauvegarde dans un PostgreSQL jetable et compte les lignes | dimanche 04h00 | `/var/log/edutech/test-restore.log` |

- **Chiffrement** : GPG symétrique AES-256 ; phrase de passe dans `/etc/edutech/backup.pass` (root, 600).
  **À copier hors ligne** : sans elle, aucune restauration n'est possible.
- **Intégrité** : une empreinte SHA-256 par archive, vérifiée avant toute restauration.
- **Atomicité** : écriture en `.part` puis renommage. Une sauvegarde qui échoue ne laisse jamais d'archive tronquée sous un nom valide.
- **Rotation** : 7 jours (`RETENTION_DAYS`) ; journaux d'audit rotés chaque semaine, 12 semaines (`logrotate`).
- **Journal d'audit** : `/var/log/edutech/backup.log` + syslog (`journalctl -t edutech-backup`).
- **Supervision** : `backup.sh` écrit `edutech_backup_last_success_timestamp_seconds` (collecteur textfile de node_exporter). Grafana alerte au-delà de 26 h sans succès.
- **Robustesse** : `set -Eeuo pipefail`, piège `ERR` (ligne fautive journalisée), verrou `flock`, une cible en échec n'empêche pas les autres, code de sortie ≠ 0 en cas d'erreur.

Côté LDAP (à coordonner avec l'admin Réseau & Identité) : installer les scripts sur
ldap-samba, puis remplacer la ligne cron par `backup.sh ldap`.

---

## 4. Procédure de restauration après incident (PRA)

```bash
sudo /opt/edutech/scripts/backup/restore.sh list                    # archives disponibles
sudo /opt/edutech/scripts/backup/restore.sh verify <archive.gpg>    # empreinte + déchiffrement
```

**Base de données corrompue / table supprimée**
```bash
sudo /opt/edutech/scripts/backup/restore.sh db /var/backups/edutech/<hôte>_db-edutech_<date>.dump.gz.gpg
```

**Perte complète du volume**
```bash
cd /opt/edutech/docker && sudo docker compose stop api db
sudo /opt/edutech/scripts/backup/restore.sh volume <archive_vol>.tar.gz.gpg edutech_db-data
sudo docker compose start db api
```

**Annuaire LDAP** (sur ldap-samba) : `sudo restore.sh ldap <archive_ldap-data>.ldif.gz.gpg`
(arrête slapd, met l'ancienne base de côté, recharge avec `slapadd`, redémarre).

Scénario testé : `DROP TABLE courses` → l'API renvoie 500 → `restore.sh db` → l'API renvoie 200.
Archive altérée d'un seul octet → refusée (« Empreinte SHA-256 invalide »).

---

## 5. Supervision

- **Prometheus** (`monitoring/prometheus/prometheus.yml`) : node_exporter des 6 VMs + cAdvisor, toutes les 15 s, rétention 15 jours.
- **Grafana** : source de données, tableau de bord et alertes **provisionnés depuis git** (aucune configuration manuelle).
  Tableau de bord « EduTech — Santé de l'infrastructure » : cibles en ligne, conteneurs actifs, âge de la sauvegarde, CPU / mémoire / disque / E/S / réseau par VM, CPU / mémoire / réseau par conteneur.

| Alerte | Seuil |
|---|---|
| Saturation mémoire | > 90 % pendant 2 min |
| Espace disque faible | < 10 % libre pendant 5 min |
| Arrêt de conteneur applicatif | proxy/portal/api/db absent (~2 min) |
| Cible injoignable | `up == 0` pendant 1 min |
| Sauvegarde trop ancienne | > 26 h |
| CPU saturé | > 90 % pendant 5 min |

`scripts/maintenance/healthcheck.sh` (cron toutes les 15 min) contrôle aussi les conteneurs, le disque,
l'expiration du certificat TLS (< 30 jours) et l'âge de la dernière sauvegarde.

---

## 6. Flux réseau requis (à valider avec l'admin Réseau)

| Source | Destination | Port | Raison |
|---|---|---|---|
| Internet (routeur, DNAT) | docker-host 10.10.10.20 | 80, 443/TCP | reverse proxy |
| monitoring 10.10.30.30 | toutes les VMs | 9100/TCP | node_exporter |
| monitoring 10.10.30.30 | docker-host | 8080/TCP | cAdvisor |
| bastion | monitoring | 22/TCP | tunnel SSH vers Grafana |

> Docker insère ses propres règles pour les ports publiés : elles passent
> **avant** les règles INPUT du docker-host. Le filtrage de 80/443/8080 doit donc
> se faire sur le **routeur** (chaîne forward), ou dans la chaîne `DOCKER-USER`.

---

## 7. Captures d'écran à produire (guide d'exploitation + démo)

Ranger les captures dans `docs/captures/` avec le numéro en préfixe
(ex. `docs/captures/03-headers-securite.png`). Chaque capture doit montrer
le **nom de la VM** dans l'invite (`admin@docker-host:~$`) pour prouver où elle a été prise.

| # | Sur | Commande / action | Ce qu'on doit voir |
|---|---|---|---|
| 01 | docker-host | `sudo docker compose ps` | 5 conteneurs `Up (healthy)` |
| 02 | navigateur client | `https://portal.edutech.local` | cadenas valide + liste des 3 cours |
| 03 | client | `curl -I https://portal.edutech.local` | `HTTP/2 200` + tous les en-têtes de sécurité |
| 04 | client | `curl -I http://portal.edutech.local` | `301` vers https |
| 05 | client | `openssl s_client -connect portal.edutech.local:443 -tls1_1` | échec (TLS 1.1 refusé) |
| 06 | client | `for i in $(seq 60); do curl -s -o /dev/null -w '%{http_code}\n' https://api.edutech.local/api/info; done \| sort \| uniq -c` | des `200` puis des `429` |
| 07 | docker-host | `sudo docker network inspect edutech_backend \| grep -i internal` | `"Internal": true` |
| 08 | docker-host | `sudo docker exec edutech-proxy nc -zw2 db 5432` | échec : le proxy ne voit pas la base |
| 09 | docker-host | `sudo docker exec edutech-api id` | `uid=10001(api)` (non root) |
| 10 | docker-host | `sudo /opt/edutech/scripts/backup/backup.sh all` | journal « Sauvegarde terminée avec succès » |
| 11 | docker-host | `ls -lh /var/backups/edutech/` et `file <archive>.gpg` | archives `-rw-------` + « AES with 256-bit key » |
| 12 | docker-host | `sudo cat /etc/cron.d/edutech-backup` | planification cron |
| 13 | docker-host | `sudo docker exec edutech-db psql -U edutech_admin -d edutech -c "DROP TABLE courses;"` puis recharger le portail | portail en erreur |
| 14 | docker-host | `sudo restore.sh db <archive>` puis recharger le portail | cours de retour |
| 15 | docker-host | `sudo /opt/edutech/scripts/backup/test-restore.sh` | « TEST RÉUSSI » |
| 16 | navigateur (tunnel) | Grafana → tableau de bord EduTech | panneaux remplis, cibles en ligne = 7 |
| 17 | navigateur | Prometheus `http://localhost:9090/targets` (tunnel `-L 9090:127.0.0.1:9090`) | toutes les cibles `UP` |
| 18 | docker-host | `sudo docker stop edutech-api`, attendre ~2 min | Grafana : alerte « Arrêt de conteneur » **Firing** |
| 19 | docker-host | `sudo docker start edutech-api` | l'alerte repasse à Normal |
| 20 | — | `git log --oneline --graph --all` | historique des branches feat/* |

Astuce démo (livrable 3) : enchaîner 13 → 14 puis 18 → 19, c'est la « simulation d'une panne » demandée.
