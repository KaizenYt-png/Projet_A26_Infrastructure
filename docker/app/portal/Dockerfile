# Portail EduTech — fichiers statiques servis par nginx NON privilégié (UID 101, port 8080)
FROM nginxinc/nginx-unprivileged:1.27-alpine

COPY nginx-portal.conf /etc/nginx/conf.d/default.conf
COPY html/ /usr/share/nginx/html/

EXPOSE 8080
