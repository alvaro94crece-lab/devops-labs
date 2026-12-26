#!/usr/bin/env bash
#
# preparar_entorno.sh - levanta los dos servidores del lab (web1 y web2)
#
# Uso: ./scripts/preparar_entorno.sh
#
# Genera una clave SSH solo para el lab (si no existe), construye la imagen,
# arranca los contenedores y guarda sus huellas SSH en ./known_hosts para que
# Ansible no pregunte "Are you sure you want to continue connecting".
#
# Autor: Alvaro Blanco Garay

set -euo pipefail

cd "$(dirname "$0")/.."

mkdir -p entorno/claves
if [[ ! -f entorno/claves/id_lab ]]; then
    # ed25519: clave corta y moderna. -N "" la deja sin frase de paso, cosa que
    # solo es aceptable porque es una clave desechable para contenedores locales.
    ssh-keygen -q -t ed25519 -N "" -C "lab-ansible" -f entorno/claves/id_lab
    echo "clave generada en entorno/claves/id_lab"
fi

docker compose -f entorno/compose.yaml up -d --build --quiet-pull

# sshd tarda un momento en aceptar conexiones. Se espera a que conteste.
: > known_hosts
for puerto in 2221 2222; do
    for _ in $(seq 1 20); do
        if ssh-keyscan -T 2 -p "$puerto" -t ed25519 127.0.0.1 >> known_hosts 2>/dev/null; then
            break
        fi
        sleep 1
    done
done

if [[ $(wc -l < known_hosts) -ne 2 ]]; then
    echo "no he podido leer la huella SSH de los dos servidores" >&2
    exit 1
fi
echo "servidores listos: web1 (127.0.0.1:2221) y web2 (127.0.0.1:2222)"
