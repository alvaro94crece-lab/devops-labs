#!/usr/bin/env bash
#
# preparar_repo.sh - monta un repositorio de prueba con la aplicacion y el pipeline
#
# Uso: ./scripts/preparar_repo.sh [carpeta]     (por defecto ../../precios-ci)
#
# Copia app/ a la raiz del repositorio nuevo y el workflow a .github/workflows,
# que es donde GitHub lo busca. Deja un primer commit en main.
#
# Autor: Alvaro Blanco Garay

set -euo pipefail

lab=$(cd "$(dirname "$0")/.." && pwd)
destino=${1:-$lab/../../precios-ci}

if [[ -e $destino ]]; then
    echo "ya existe $destino; borralo o elige otra carpeta" >&2
    exit 1
fi

mkdir -p "$destino/.github/workflows"
# El punto final copia tambien .gitignore y .dockerignore
cp -R "$lab/app/." "$destino/"
cp "$lab/workflows/ci.yml" "$destino/.github/workflows/ci.yml"
cp "$lab/workflows/zizmor.yml" "$destino/.github/zizmor.yml"
rm -rf "$destino"/informes "$destino"/.venv* "$destino"/.pytest_cache "$destino"/.ruff_cache "$destino"/.coverage "$destino"/*.egg-info
find "$destino" -name __pycache__ -type d -prune -exec rm -rf {} +

cd "$destino"
git init -q -b main
git add .
git -c user.name="${GIT_AUTHOR_NAME:-precios}" \
    -c user.email="${GIT_AUTHOR_EMAIL:-precios@example.com}" \
    commit -q -m "Servicio de precios con pipeline de CI"

echo "repositorio creado en $(pwd)"
git log --oneline
git ls-files | sed 's/^/  /'
