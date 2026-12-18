#!/usr/bin/env bash
#
# buscar_en_capas.sh - busca un texto en todas las capas de una imagen
#
# Un fichero borrado en un RUN posterior deja de verse en el contenedor, pero
# sigue dentro de la capa en la que se copio. Este script exporta la imagen,
# abre capa por capa y busca en los ficheros.
#
#   ./scripts/buscar_en_capas.sh existencias:original PROVEEDOR_TOKEN=
#
# Sale con 1 si encuentra algo, para poder usarlo en un pipeline.
#
# Autor: Alvaro Blanco Garay

set -euo pipefail

if [[ $# -ne 2 ]]; then
    echo "uso: $0 IMAGEN TEXTO" >&2
    exit 2
fi
imagen=$1
texto=$2

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
docker save "$imagen" | tar -x -C "$tmp"

encontrado=0
revisadas=0
# Las capas son los .tar (comprimidos o no) que hay dentro de la imagen.
# tar -t falla con los que no lo son (los JSON de metadatos) y se saltan.
while IFS= read -r blob; do
    tar -tf "$blob" > /dev/null 2>&1 || continue
    revisadas=$((revisadas + 1))
    capa=$(mktemp -d -p "$tmp")
    # --no-same-owner y excluir /dev para que funcione sin ser root
    tar -xf "$blob" -C "$capa" --no-same-owner --exclude='dev/*' 2> /dev/null || true
    while IFS= read -r fichero; do
        echo "capa $(basename "$blob" | cut -c1-12): /${fichero#"$capa"/}"
        encontrado=1
    done < <(grep -rlsIF --exclude-dir=proc -- "$texto" "$capa" || true)
    chmod -R u+w "$capa" && rm -rf "$capa"
done < <(find "$tmp" -type f -size +0)

echo "capas revisadas: $revisadas"
if [[ $encontrado -eq 1 ]]; then
    echo "el texto esta dentro de la imagen"
    exit 1
fi
echo "ni rastro del texto"
