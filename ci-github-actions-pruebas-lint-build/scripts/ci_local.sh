#!/usr/bin/env bash
#
# ci_local.sh - ejecuta en tu maquina lo mismo que el pipeline
#
# Uso: ./scripts/ci_local.sh
#
# Para cada version de Python de la matriz que tengas instalada crea un
# entorno virtual limpio, instala con "make instalar" y pasa "make lint" y
# "make test". Si hay Docker, construye la imagen y le pasa la prueba de humo.
# Variable BASE: imagen base alternativa para el build (por defecto la oficial).
#
# Autor: Alvaro Blanco Garay

set -euo pipefail

cd "$(dirname "$0")/../app"
versiones=(3.11 3.12 3.13)
fallos=0
probadas=0

for v in "${versiones[@]}"; do
    if ! command -v "python$v" >/dev/null; then
        echo "== python $v: no instalado, se salta"
        continue
    fi
    echo "== python $v"
    entorno=".venv-$v"
    rm -rf "$entorno"
    "python$v" -m venv "$entorno"
    # Se usa el python del entorno para todo; ruff tambien sale de ahi.
    # La salida de la instalacion va a un fichero y solo se ensena si falla.
    if ! PATH="$PWD/$entorno/bin:$PATH" make -s instalar PYTHON=python >"$entorno/instalar.log" 2>&1; then
        cat "$entorno/instalar.log"
        echo "== python $v: FALLA al instalar"
        fallos=$((fallos + 1))
        continue
    fi
    if PATH="$PWD/$entorno/bin:$PATH" make -s lint PYTHON=python &&
        PATH="$PWD/$entorno/bin:$PATH" make -s test PYTHON=python; then
        echo "== python $v: bien"
    else
        echo "== python $v: FALLA"
        fallos=$((fallos + 1))
    fi
    probadas=$((probadas + 1))
done

if command -v docker >/dev/null && docker info >/dev/null 2>&1; then
    echo "== imagen"
    if make -s build ETIQUETA=local BASE="${BASE:-python:3.12-slim-bookworm}" &&
        make -s humo ETIQUETA=local; then
        echo "== imagen: bien"
    else
        echo "== imagen: FALLA"
        fallos=$((fallos + 1))
    fi
else
    echo "== imagen: no hay Docker, se salta"
fi

echo
echo "versiones probadas: $probadas, fallos: $fallos"
[[ $fallos -eq 0 ]]
