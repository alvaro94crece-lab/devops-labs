#!/usr/bin/env bash
#
# limpiar.sh - borra lo que generan los pasos del lab
#
# Uso: ./scripts/limpiar.sh [carpeta del repo de prueba]
#
# Quita los entornos virtuales, los informes y las imagenes locales. El
# repositorio de prueba solo se borra si se pasa su ruta y se confirma.
#
# Autor: Alvaro Blanco Garay

set -euo pipefail

cd "$(dirname "$0")/../app"
rm -rf .venv-3.* informes .pytest_cache .ruff_cache .coverage ./*.egg-info
find . -name __pycache__ -type d -prune -exec rm -rf {} +
echo "borrados entornos e informes de app/"

if command -v docker >/dev/null && docker info >/dev/null 2>&1; then
    docker image ls -q precios | sort -u | xargs -r docker image rm -f >/dev/null
    echo "borradas las imagenes precios:*"
fi

if [[ -n ${1:-} ]]; then
    read -r -p "borrar el repositorio de prueba $1? [s/N] " respuesta
    if [[ $respuesta == s ]]; then
        rm -rf -- "$1"
        echo "borrado $1"
    fi
fi
