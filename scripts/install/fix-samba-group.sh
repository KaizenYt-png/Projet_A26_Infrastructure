#!/bin/bash
# Contournement du bug SSSD sur Ubuntu : création du groupe local pour Samba
if ! getent group etudiants > /dev/null; then
    groupadd -g 10001 etudiants
    echo "Groupe 'etudiants' créé localement (GID 10001)."
else
    echo "Le groupe 'etudiants' existe déjà."
fi
