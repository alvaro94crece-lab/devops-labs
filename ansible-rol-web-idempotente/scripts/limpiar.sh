#!/usr/bin/env bash
#
# limpiar.sh - desmonta el entorno del lab
#
# Uso: ./scripts/limpiar.sh [--todo]
#
# Para y borra los contenedores web1 y web2 y su imagen. Con --todo borra
# también la clave SSH del lab, known_hosts y el fichero .vault_pass.
# group_vars/web/vault.yml no se toca: es tuyo y va cifrado.
#
# Autor: Alvaro Blanco Garay

set -euo pipefail

cd "$(dirname "$0")/.."

docker compose -f entorno/compose.yaml down --rmi local --remove-orphans
docker image rm -f lab-ansible-servidor >/dev/null 2>&1 || true
echo "contenedores e imagen borrados"

if [[ ${1:-} == --todo ]]; then
    rm -rf entorno/claves known_hosts .vault_pass
    echo "borradas la clave del lab, known_hosts y .vault_pass"
fi
