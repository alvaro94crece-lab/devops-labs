#!/usr/bin/env bash
#
# crear_secretos.sh - genera las contrasenas de la base de datos
#
# Crea secretos/clave_admin.txt y secretos/clave_api.txt. Si ya existen no los
# toca: cambiar el fichero no cambia la contrasena dentro de PostgreSQL.
#
# Autor: Alvaro Blanco Garay

set -euo pipefail
cd "$(dirname "$0")/.."

# La carpeta es 700: en el anfitrion solo entra su dueno. Los ficheros son 644
# porque Compose los monta tal cual y dentro los lee otro usuario (uid 10001).
mkdir -p secretos
chmod 700 secretos

for nombre in clave_admin clave_api; do
    fichero=secretos/$nombre.txt
    if [[ -s $fichero ]]; then
        echo "ya existe  $fichero"
        continue
    fi
    openssl rand -hex 24 > "$fichero"
    chmod 644 "$fichero"
    echo "creado     $fichero"
done
