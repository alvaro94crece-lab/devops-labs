#!/usr/bin/env bash
#
# humo.sh - arranca la imagen recien construida y comprueba que contesta
#
# Uso: ./humo.sh imagen:etiqueta
# Sale con 1 si el contenedor no llega a estar sano o calcula mal.
#
# Autor: Alvaro Blanco Garay

set -euo pipefail

imagen=${1:?uso: $0 imagen:etiqueta}
nombre="humo-$$"

# Pase lo que pase, el contenedor de prueba se borra al salir
trap 'docker rm -f "$nombre" >/dev/null 2>&1 || true' EXIT

docker run -d --name "$nombre" -p 127.0.0.1::8080 "$imagen" >/dev/null
puerto=$(docker port "$nombre" 8080/tcp | head -1 | cut -d: -f2)

# Espera al healthcheck de la imagen, como mucho 30 segundos
for _ in $(seq 30); do
    estado=$(docker inspect -f '{{.State.Health.Status}}' "$nombre")
    [[ $estado == healthy ]] && break
    sleep 1
done
echo "estado del contenedor: $estado"
[[ $estado == healthy ]] || { docker logs "$nombre"; exit 1; }

curl -fsS "http://127.0.0.1:$puerto/salud"
echo
total=$(curl -fsS -d '{"lineas":[{"precio":"12.50","unidades":1}]}' \
    "http://127.0.0.1:$puerto/total")
echo "$total"
[[ $total == *'"total": "15.13"'* ]] || { echo "el total no cuadra"; exit 1; }

usuario=$(docker exec "$nombre" id -u)
echo "uid dentro del contenedor: $usuario"
[[ $usuario != 0 ]] || { echo "la imagen corre como root"; exit 1; }
echo "prueba de humo superada"
