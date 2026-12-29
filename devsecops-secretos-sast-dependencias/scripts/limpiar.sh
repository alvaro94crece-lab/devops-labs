#!/usr/bin/env bash
#
# limpiar.sh - borra lo que genera el lab
#
# Uso: ./scripts/limpiar.sh [--todo]
#
# Borra la carpeta trabajo/ (el repositorio de la API, su copia reescrita y
# el worktree de la versión heredada). Con --todo borra también los entornos
# virtuales .venv y .venv-api. checkov, si lo instalaste con pipx, se quita
# con "pipx uninstall checkov".
#
# Autor: Alvaro Blanco Garay

set -euo pipefail

cd "$(dirname "$0")/.."

rm -rf trabajo
echo "borrada la carpeta trabajo/"

if [[ ${1:-} == --todo ]]; then
    rm -rf .venv .venv-api
    echo "borrados .venv y .venv-api"
fi
