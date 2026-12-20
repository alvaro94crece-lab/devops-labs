#!/usr/bin/env bash
#
# probar_copia.sh - restaura una copia en un PostgreSQL desechable
#
#   ./scripts/probar_copia.sh copias/tienda-20261220-160000.dump
#
# No toca la base de verdad: levanta un contenedor aparte, sin red, restaura
# ahi, cuenta los pedidos y lo borra.
#
# Autor: Alvaro Blanco Garay

set -euo pipefail

copia=${1:?uso: $0 fichero.dump}
[[ -r $copia ]] || { echo "no puedo leer $copia" >&2; exit 1; }

prueba=prueba-copia-$$
trap 'docker rm -f -v "$prueba" >/dev/null 2>&1' EXIT

docker run -d --name "$prueba" --network none \
    -e POSTGRES_PASSWORD=desechable -e POSTGRES_DB=tienda \
    postgres:16-bookworm >/dev/null

for _ in {1..60}; do
    docker exec "$prueba" pg_isready -q -h 127.0.0.1 -U postgres && break
    sleep 1
done

# --no-privileges: los GRANT son para el usuario api, que aqui no existe
docker exec -i "$prueba" pg_restore -U postgres -d tienda \
    --exit-on-error --no-privileges < "$copia"

n=$(docker exec "$prueba" psql -U postgres -d tienda -Atc 'SELECT count(*) FROM pedidos')
echo "restaurada: $n pedidos"
