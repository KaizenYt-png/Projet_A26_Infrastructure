# Projet_A26_Infrastructure
# EduTech Campus — Infrastructure Linux & DevSecOps

![Statut](https://img.shields.io/badge/Statut-Terminé-success)
![Cours](https://img.shields.io/badge/Cours-420--3R4--VL-blue)
![Cégep](https://img.shields.io/badge/Cégep-Valleyfield-orange)

**Projet A26 — Plateforme d'Hébergement Sécurisée et Observabilité Haute Disponibilité**

## 📋 Contexte du Projet
La jeune pousse québécoise **EduTech Campus Inc.** déploie une solution SaaS d'apprentissage interactif. Ce dépôt contient l'intégralité de l'infrastructure réseau, des configurations systèmes et des scripts d'automatisation (Infrastructure as Code) déployés sur serveurs Linux.

Le projet applique les meilleures pratiques de l'industrie : **DevSecOps**, **Zéro Confiance**, cloisonnement réseau strict et supervision continue.

## 👥 Équipe & Répartition
Le projet a été réalisé en binôme, avec une spécialisation complémentaire :
*   **Malick Fofana - KaizenYt-png ** — *Admin Réseau & Identité* (Piliers 1 & 2)
    *   Routage, nftables, DNS (BIND9), DHCP, OpenLDAP, SSSD/PAM, Samba, CUPS.
*   **Scott Ryan Kayitare - SORIKANTI ** — *Ingénieur DevSecOps & Cloud* (Piliers 3, 4 & 5)
    *   Docker Compose, Nginx TLS, Scripts Bash, Sauvegardes (PRA), Prometheus/Grafana.

## 🏗️ Architecture Réseau
L'infrastructure est segmentée en 3 zones étanches (cliquez sur le schéma pour agrandir) :

| Zone | Sous-réseau | Passerelle | Rôle |
| :--- | :--- | :--- | :--- |
| **DMZ** | `10.10.10.0/24` | `10.10.10.1` | Reverse Proxy Nginx & Stack Docker |
| **LAN** | `10.10.20.0/24` | `10.10.20.1` | Serveurs DNS/DHCP, LDAP, Samba, CUPS |
| **Gestion** | `10.10.30.0/24` | `10.10.30.1` | Bastion SSH & Monitoring |

> 📌 <img width="424" height="623" alt="image" src="https://github.com/user-attachments/assets/0076b93d-2274-435a-8ffe-9f391d200d3b" />


## 🛠️ Stack Technique
*   **Système d'exploitation** : Ubuntu Server 26.04 LTS
*   **Réseau & Sécurité** : nftables, IP Forwarding, DNAT, UFW
*   **Services Réseau** : BIND9 (DNS), isc-dhcp-server (DHCP)
*   **Identité & Stockage** : OpenLDAP, SSSD, PAM, Samba, CUPS
*   **Conteneurisation** : Docker, Docker Compose
*   **Web & Proxy** : Nginx (TLS/HTTP2, Rate Limiting), Certificats auto-signés
*   **Observabilité** : Prometheus, Node Exporter, cAdvisor, Grafana (Dashboards & Alerting)

## 📂 Structure du Dépôt
```text
├── docs/               # Documentation technique (architecture, matrice des flux)
├── network/            # Configurations Netplan, nftables, BIND9, DHCP
├── ldap/               # Fichiers LDIF, configuration SSSD et PAM
├── samba/              # Configuration du partage de fichiers
├── cups/               # Configuration de l'imprimante réseau
├── docker/             # Dockerfiles, docker-compose.yml, configs Nginx
├── monitoring/         # Config Prometheus, dashboards et alertes Grafana
└── scripts/            # Scripts Bash (installation, sauvegardes, maintenance)
