#!/usr/bin/env bash
#
# comprobar.sh - revisa que una imagen cumple lo minimo para ir a produccion
#
#   ./scripts/comprobar.sh existencias:1.0.0
#
# Sale con 1 si algo no pasa, asi que sirve como paso de un pipeline.
#
# Autor: Alvaro Blanco Garay

set -uo pipefail

if [[ $# -ne 1 ]]; then
    echo "uso: $0 IMAGEN" >&2
    exit 2
fi
imagen=$1
dir=$(cd "$(dirname "$0")" && pwd)
max_mb=50
fallos=0

resultado() { # OK|MAL descripcion
    printf '%-4s %s\n' "$1" "$2"
    if [[ $1 == MAL ]]; then fallos=$((fallos + 1)); fi
}
config() { docker image inspect --format "$1" "$imagen"; }

if ! docker image inspect "$imagen" > /dev/null 2>&1; then
    echo "no existe la imagen $imagen" >&2
    exit 2
fi

mb=$(($(docker save "$imagen" | wc -c) / 1000000))
if [[ $mb -le $max_mb ]]; then
    resultado OK "tamaño exportado: $mb MB (maximo $max_mb)"
else
    resultado MAL "tamaño exportado: $mb MB (maximo $max_mb)"
fi

usuario=$(config '{{.Config.User}}')
case "${usuario%%:*}" in
    "" | 0 | root) resultado MAL "corre como root" ;;
    *) resultado OK "usuario sin privilegios: $usuario" ;;
esac

if [[ $(config '{{if .Config.Healthcheck}}si{{end}}') == si ]]; then
    resultado OK "tiene HEALTHCHECK"
else
    resultado MAL "no tiene HEALTHCHECK"
fi

if salida=$("$dir/buscar_en_capas.sh" "$imagen" "PROVEEDOR_TOKEN=" 2>&1); then
    resultado OK "sin el .env en ninguna capa"
else
    resultado MAL "secreto dentro de la imagen: $(grep '^capa' <<< "$salida" | head -n1)"
fi

# Arranca en solo lectura y sin capacidades, y mide cuanto tarda en pararse
cont=$(docker run -d --network none --read-only --cap-drop ALL \
    --security-opt no-new-privileges "$imagen")
sleep 2
if [[ $(docker inspect -f '{{.State.Running}}' "$cont") == true ]]; then
    resultado OK "arranca en solo lectura y sin capacidades"
    inicio=$SECONDS
    docker stop "$cont" > /dev/null
    codigo=$(docker inspect -f '{{.State.ExitCode}}' "$cont")
    if [[ $codigo -eq 0 ]]; then
        resultado OK "se para limpio (codigo 0, $((SECONDS - inicio)) s)"
    else
        resultado MAL "no se para limpio (codigo $codigo, $((SECONDS - inicio)) s)"
    fi
else
    resultado MAL "no arranca en solo lectura y sin capacidades"
fi
docker rm -f "$cont" > /dev/null

echo
echo "fallos: $fallos"
[[ $fallos -eq 0 ]]
