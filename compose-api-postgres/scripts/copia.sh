#!/usr/bin/env bash
#
# copia.sh - copia de seguridad de la base con pg_dump
#
# Deja copias/tienda-FECHA.dump en formato propio de PostgreSQL (comprimido).
# Se puede lanzar con todo en marcha.
#
# Autor: Alvaro Blanco Garay

set -euo pipefail
cd "$(dirname "$0")/.."

umask 077
mkdir -p copias
destino=copias/tienda-$(date +%Y%m%d-%H%M%S).dump

# Se escribe con otro nombre y se renombra al final: si pg_dump falla a medias
# no queda un fichero que parezca una copia buena.
trap 'rm -f "$destino.parcial"' EXIT
docker compose exec -T db pg_dump -U postgres -Fc tienda > "$destino.parcial"
mv "$destino.parcial" "$destino"
echo "$destino ($(stat -c %s "$destino") bytes)"
