#!/bin/bash

# ==========================================
# Script de sauvegarde LDAP & Samba (PRA)
# ==========================================

# Arrêt du script en cas d'erreur
set -e

# Variables
DATE=$(date +%Y-%m-%d_%H-%M)
BACKUP_DIR="/opt/backups"
TEMP_DIR="/tmp/backup_temp"
LOG_FILE="/var/log/backup-edutech.log"

echo "[$(date)] --- Début de la sauvegarde ---" | tee -a $LOG_FILE

# 1. Création du dossier temporaire
mkdir -p $TEMP_DIR

# 2. Sauvegarde de LDAP (slapcat génère un fichier .ldif)
echo "[$(date)] Exportation de la base LDAP..." | tee -a $LOG_FILE
slapcat -l $TEMP_DIR/ldap_backup.ldif

# 3. Sauvegarde de Samba (Dossiers et Config)
echo "[$(date)] Archivage des données Samba..." | tee -a $LOG_FILE
tar -czf $TEMP_DIR/samba_data.tar.gz /srv/samba/etudiants /etc/samba/smb.conf

# 4. Création de l'archive finale
tar -czf $BACKUP_DIR/edutech_backup_$DATE.tar.gz -C $TEMP_DIR .

# 5. Chiffrement avec GPG (mot de passe stocké dans /root/)
echo "[$(date)] Chiffrement de la sauvegarde..." | tee -a $LOG_FILE
gpg --batch --yes --passphrase-file /root/.backup_passphrase -c $BACKUP_DIR/edutech_backup_$DATE.tar.gz

# 6. Nettoyage (on supprime l'archive en clair, on ne garde que le .gpg)
rm $BACKUP_DIR/edutech_backup_$DATE.tar.gz
rm -rf $TEMP_DIR/*

# 7. Rotation : on garde seulement les 7 derniers jours de sauvegarde
find $BACKUP_DIR -name "*.gpg" -type f -mtime +7 -delete

echo "[$(date)] --- Sauvegarde terminée avec succès ---" | tee -a $LOG_FILE
