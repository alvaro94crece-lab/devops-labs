#!/usr/bin/env bash
#
# limpiar.sh - borra los contenedores y las imagenes del lab
#
# No toca la imagen base de Go ni el resto de tu Docker. Para recuperar el
# espacio de la cache de compilacion: docker builder prune
#
# Autor: Alvaro Blanco Garay

docker rm -f api-original api > /dev/null 2>&1
docker image ls --format '{{.Repository}}:{{.Tag}}' existencias | while read -r img; do
    docker image rm "$img" > /dev/null && echo "borrada $img"
done
rm -f "$(dirname "$0")/../app/.env"
