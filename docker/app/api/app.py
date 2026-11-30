"""API backend EduTech Campus.

Endpoints :
  GET  /health        état de l'API et de la connexion à la base (healthcheck)
  GET  /api/info      informations de version
  GET  /api/courses   liste des cours (lecture en base PostgreSQL)
"""
import os
import socket

import psycopg
from flask import Flask, jsonify

app = Flask(__name__)


def _read_secret(path_var: str) -> str:
    """Lit un secret Docker (/run/secrets/...) au lieu d'une variable en clair."""
    with open(os.environ[path_var], encoding="utf-8") as fh:
        return fh.read().strip()


def get_conn():
    return psycopg.connect(
        host=os.environ.get("DB_HOST", "db"),
        dbname=os.environ.get("DB_NAME", "edutech"),
        user=os.environ.get("DB_USER", "edutech_app"),
        password=_read_secret("DB_PASSWORD_FILE"),
        connect_timeout=3,
    )


@app.get("/health")
def health():
    try:
        with get_conn() as conn:
            conn.execute("SELECT 1")
        return jsonify(status="ok", db="up"), 200
    except Exception:  # noqa: BLE001 - on ne divulgue pas le détail de l'erreur
        app.logger.exception("Healthcheck : base injoignable")
        return jsonify(status="degraded", db="down"), 503


@app.get("/api/info")
def info():
    return jsonify(service="edutech-api", version="1.0", host=socket.gethostname())


@app.get("/api/courses")
def courses():
    with get_conn() as conn:
        rows = conn.execute(
            "SELECT code, title, teacher FROM courses ORDER BY code"
        ).fetchall()
    return jsonify([{"code": c, "title": t, "teacher": p} for c, t, p in rows])


@app.errorhandler(404)
def not_found(_):
    return jsonify(error="not found"), 404
