#!/usr/bin/env bash
#
# preparar_web.sh - script que dejó el proveedor para montar un servidor web
#
# Uso (en el servidor, como root): ./preparar_web.sh
#
# Se conserva tal cual para el lab, con sus fallos. No lo uses como modelo:
#  - cada vez que se ejecuta vuelve a añadir líneas a nginx.conf;
#  - la clave de la API va escrita aquí dentro;
#  - reinicia nginx aunque no haya cambiado nada, y sin comprobar la config.
#
# Autor: Alvaro Blanco Garay

set -e

apt-get update
apt-get install -y nginx

# Ocultar la versión de nginx en las cabeceras
sed -i '/http {/a \        server_tokens off;' /etc/nginx/nginx.conf

mkdir -p /var/www/tienda
echo "<h1>Tienda</h1>" > /var/www/tienda/index.html

cat > /etc/nginx/sites-available/tienda <<FIN
server {
    listen 80 default_server;
    root /var/www/tienda;
    client_max_body_size 10m;

    location /api/ {
        proxy_pass http://10.0.0.20:8080/;
        proxy_set_header X-Api-Key "CLAVE-DE-EJEMPLO-NO-REAL-0001";
    }
}
FIN

ln -s /etc/nginx/sites-available/tienda /etc/nginx/sites-enabled/tienda
rm -f /etc/nginx/sites-enabled/default

service nginx restart
