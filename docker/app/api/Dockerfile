# API EduTech — image minimale, utilisateur non root
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt \
 && useradd --system --uid 10001 --no-create-home --shell /usr/sbin/nologin api

COPY app.py .

USER api
EXPOSE 5000

# 2 workers suffisent pour un VM de 2 vCPU ; logs vers stdout (collectés par Docker)
CMD ["gunicorn", "--bind", "0.0.0.0:5000", "--workers", "2", \
     "--worker-tmp-dir", "/tmp", "--access-logfile", "-", "app:app"]
