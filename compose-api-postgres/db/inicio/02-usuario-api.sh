#!/usr/bin/env bash
#
# 02-usuario-api.sh - crea el usuario con el que se conecta la API
#
# Lo ejecuta la imagen de postgres al crear la base, despues de 01-esquema.sql.
# Es un .sh y no un .sql porque tiene que leer la contrasena de un secreto.
#
# Autor: Alvaro Blanco Garay

set -euo pipefail

# En una asignacion aparte: si el secreto no se puede leer, set -e corta aqui.
# Metido directamente en la linea de psql, el fallo se ignoraria y el usuario
# se crearia sin contrasena.
clave=$(< /run/secrets/clave_api)

# :'clave' hace que psql entrecomille el valor, lleve los caracteres que lleve
psql -v ON_ERROR_STOP=1 -v clave="$clave" \
    --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<'SQL'
CREATE ROLE api LOGIN PASSWORD :'clave';
GRANT SELECT, INSERT ON pedidos TO api;
SQL
