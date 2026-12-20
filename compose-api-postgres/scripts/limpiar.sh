#!/usr/bin/env bash
#
# limpiar.sh - borra contenedores, redes, imagenes y DATOS de los dos montajes
#
# Autor: Alvaro Blanco Garay

cd "$(dirname "$0")/.." || exit 1

read -r -p "Se borran los pedidos y los secretos. Escribe 'borrar' para seguir: " respuesta
[[ $respuesta == borrar ]] || { echo "no se ha tocado nada"; exit 1; }

docker compose -f compose.original.yaml down -v --rmi local
docker compose down -v --rmi local
rm -rf secretos rescate.sql
echo "listo (las copias de copias/ no se tocan)"
