#!/usr/bin/env bash
#
# preparar_repo.sh - crea el repositorio de trabajo del lab
#
# Uso: ./scripts/preparar_repo.sh
#
# Crea trabajo/app-pedidos, un repositorio Git con la API de pedidos y tres
# commits. En el primero, config.py lleva unas claves de AWS escritas dentro;
# en el tercero alguien las "quita". Es la situación típica: el fichero actual
# está limpio, pero las claves siguen en el historial.
#
# Las claves son las de ejemplo de la documentación de AWS. No son de nadie.
# Fechas y autores fijos para que los hashes de commit salgan siempre iguales.
#
# Autor: Alvaro Blanco Garay

set -euo pipefail

cd "$(dirname "$0")/.."
LAB=$(pwd)
REPO="$LAB/trabajo/app-pedidos"

if [[ -e $REPO ]]; then
    echo "ya existe $REPO; bórralo con ./scripts/limpiar.sh si quieres empezar de cero" >&2
    exit 1
fi

mkdir -p "$REPO"
cd "$REPO"
git init -q -b main

# commit hecho con autor y fecha fijos: commitear "Nombre <correo>" fecha mensaje
commitear() {
    GIT_AUTHOR_NAME=${1% <*} GIT_AUTHOR_EMAIL=${1#*<} \
    GIT_COMMITTER_NAME=${1% <*} GIT_COMMITTER_EMAIL=${1#*<} \
    GIT_AUTHOR_DATE=$2 GIT_COMMITTER_DATE=$2 \
        git -c commit.gpgsign=false commit -q -m "$3"
}

# --- Commit 1: primera versión, con las claves de AWS dentro de config.py ---
cp "$LAB/app-pedidos/app.py" "$LAB/app-pedidos/requirements.txt" .
cat > config.py <<'PY'
"""Configuración de la API de pedidos (versión heredada)."""
import os

RUTA_SQLITE = os.environ.get("RUTA_SQLITE", "pedidos.db")

# Base de datos de producción. "Por si falta la variable".
DATABASE_URL = os.environ.get(
    "DATABASE_URL",
    "postgresql://pedidos:Tienda-2024-pedidos@db-pedidos:5432/pedidos",
)

URL_MENSAJERIA = "https://api.mensajeria.example.net/v2"
TOKEN_MENSAJERIA = os.environ.get("TOKEN_MENSAJERIA", "")

# Las facturas se suben a S3.
AWS_ACCESS_KEY_ID = "AKIAIOSFODNN7EXAMPLE"
AWS_SECRET_ACCESS_KEY = "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"
BUCKET_FACTURAS = "tienda-facturas-example"
PY
git add .
commitear "Lucia Prieto <lucia.prieto@example.com>" "2026-03-02T10:14:00+01:00" \
    "Primera versión de la API de pedidos"

# --- Commit 2: el Dockerfile ---
cp "$LAB/app-pedidos/Dockerfile" .
git add Dockerfile
commitear "Marcos Ruiz <marcos.ruiz@example.com>" "2026-04-20T17:40:00+02:00" \
    "Dockerfile para desplegar en el servidor nuevo"

# --- Commit 3: las claves salen del fichero... pero no del historial ---
cp "$LAB/app-pedidos/config.py" config.py
git add config.py
commitear "Lucia Prieto <lucia.prieto@example.com>" "2026-06-11T09:05:00+02:00" \
    "Quitar claves de AWS de config.py"

echo "repositorio creado en trabajo/app-pedidos"
git log --oneline
