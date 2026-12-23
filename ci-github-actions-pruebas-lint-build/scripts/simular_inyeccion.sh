#!/usr/bin/env bash
#
# simular_inyeccion.sh - ensena que hace GitHub con ${{ }} dentro de un run
#
# GitHub sustituye las expresiones como texto ANTES de pasarle el script a
# bash. Si el valor lo escribe otra persona (titulo de una PR, nombre de una
# rama), esa persona escribe parte del script. Aqui se repite esa sustitucion
# en local con un titulo que solo ejecuta un echo inofensivo.
#
# Uso: ./scripts/simular_inyeccion.sh ['titulo de la PR']
#
# Autor: Alvaro Blanco Garay

# Las comillas simples son a proposito: el texto tiene que llegar sin expandir
# shellcheck disable=SC2016

set -euo pipefail

titulo=${1:-'Arreglo"; echo "ESTO NO ESTABA EN EL WORKFLOW: $(id -un)"; echo "'}

# La linea tal cual aparece en ci.original.yml (comillas simples: sin expandir)
plantilla='echo "Probando el cambio ${{ github.event.pull_request.title }}"'

echo "--- 1. Expresion dentro del run (ci.original.yml)"
script=${plantilla//'${{ github.event.pull_request.title }}'/$titulo}
echo "script que recibe bash:"
echo "  $script"
echo "salida:"
bash -c "$script" | sed 's/^/  /'

echo
echo "--- 2. El valor en una variable de entorno (la forma correcta)"
# En el workflow seria:  env: TITULO: ${{ github.event.pull_request.title }}
#                        run: echo "Probando el cambio $TITULO"
seguro='echo "Probando el cambio $TITULO"'
echo "script que recibe bash:"
echo "  $seguro"
echo "salida:"
TITULO=$titulo bash -c "$seguro" | sed 's/^/  /'
