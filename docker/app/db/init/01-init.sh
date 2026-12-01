#!/bin/bash
# =============================================================================
# Initialisation de la base EduTech (exécuté UNE seule fois, au premier
# démarrage, quand le volume db-data est vide).
#
# Moindre privilège : l'API n'utilise pas le compte administrateur.
# Un rôle applicatif dédié est créé avec uniquement SELECT/INSERT/UPDATE/DELETE.
# Son mot de passe vient du secret Docker (jamais écrit dans le dépôt).
# =============================================================================
set -euo pipefail

APP_PASSWORD="$(cat /run/secrets/db_app_password)"

psql -v ON_ERROR_STOP=1 \
     --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
     -v app_user="$DB_APP_USER" -v app_password="$APP_PASSWORD" <<'EOSQL'
-- Rôle applicatif (connexion uniquement, pas de création d'objets)
CREATE ROLE :"app_user" LOGIN PASSWORD :'app_password';
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
GRANT CONNECT ON DATABASE :"DBNAME" TO :"app_user";
GRANT USAGE ON SCHEMA public TO :"app_user";

-- Schéma applicatif
CREATE TABLE courses (
    id          SERIAL PRIMARY KEY,
    code        VARCHAR(16)  NOT NULL UNIQUE,
    title       VARCHAR(200) NOT NULL,
    teacher     VARCHAR(100) NOT NULL,
    created_at  TIMESTAMPTZ  NOT NULL DEFAULT now()
);

INSERT INTO courses (code, title, teacher) VALUES
    ('420-3R4-VL', 'Administration des réseaux',        'Équipe enseignante'),
    ('420-2S5-VL', 'Systèmes d''exploitation Linux',    'Équipe enseignante'),
    ('420-4S6-VL', 'Sécurité des infrastructures',      'Équipe enseignante');

GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO :"app_user";
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO :"app_user";
EOSQL

echo "[init] Base '$POSTGRES_DB' initialisée, rôle applicatif '$DB_APP_USER' créé."
