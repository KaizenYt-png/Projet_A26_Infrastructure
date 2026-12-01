# Procédure de Sauvegarde et Restauration (PRA)

## Sauvegarde
Le script `backup-ldap-samba.sh` est exécuté tous les jours à 2h00 via `cron`.
Il génère une archive chiffrée avec GPG dans `/opt/backups/`.

## Restauration
En cas d'incident, voici la procédure pour restaurer les données :

1. Déchiffrer la dernière sauvegarde :
   `gpg --batch --passphrase-file /root/.backup_passphrase -d -o /tmp/restore.tar.gz /opt/backups/edutech_backup_XXXX.tar.gz.gpg`

2. Extraire l'archive :
   `mkdir -p /tmp/restore && tar -xzf /tmp/restore.tar.gz -C /tmp/restore`

3. Restaurer LDAP :
   `sudo systemctl stop slapd`
   `sudo slapadd -l /tmp/restore/ldap_backup.ldif`
   `sudo systemctl start slapd`

4. Restaurer Samba :
   `sudo tar -xzf /tmp/restore/samba_data.tar.gz -C /`
   `sudo systemctl restart smbd`
