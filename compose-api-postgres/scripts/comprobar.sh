#!/usr/bin/env bash
#
# comprobar.sh - revisa que el montaje en marcha cumple lo que pide el lab
#
# Sale con 1 si algo falla, para poder usarlo en un pipeline.
#
# Autor: Alvaro Blanco Garay

# Las funciones se llaman a traves de "revisar" y shellcheck no lo ve
# shellcheck disable=SC2317,SC2329
cd "$(dirname "$0")/.." || exit 1
fallos=0

revisar() {
    # revisar "descripcion" orden...
    local texto=$1
    shift
    if "$@" >/dev/null 2>&1; then
        echo "OK   $texto"
    else
        echo "MAL  $texto"
        fallos=$((fallos + 1))
    fi
}

id_de() { docker compose ps -q "$1"; }
sano() { [[ $(docker inspect -f '{{.State.Health.Status}}' "$(id_de "$1")") == healthy ]]; }
sin_puertos() { [[ $(docker inspect -f '{{len .HostConfig.PortBindings}}' "$(id_de db)") == 0 ]]; }
solo_local() { [[ $(docker compose port api 8080) == 127.0.0.1:* ]]; }
red_interna() { [[ $(docker network inspect -f '{{.Internal}}' pedidos_datos) == true ]]; }
volumen() { [[ $(docker inspect -f '{{range .Mounts}}{{.Name}} {{end}}' "$(id_de db)") == *pedidos_datos-pg* ]]; }

# Las contrasenas no deben verse en la configuracion de los contenedores
sin_claves() {
    local clave fichero entorno
    entorno=$(docker inspect -f '{{json .Config.Env}}' "$(id_de api)" "$(id_de db)") || return 1
    for fichero in secretos/clave_admin.txt secretos/clave_api.txt; do
        clave=$(< "$fichero") || return 1
        [[ -n $clave && $entorno != *"$clave"* ]] || return 1
    done
}

# La API no debe ser superusuario ni poder borrar pedidos
sin_permisos_de_mas() {
    [[ $(docker compose exec -T db psql -U postgres -d tienda -Atc \
        "SELECT rolsuper OR has_table_privilege('api', 'pedidos', 'DELETE')
         FROM pg_roles WHERE rolname = 'api'") == f ]]
}

revisar "la base de datos esta sana" sano db
revisar "la API esta sana" sano api
revisar "la API responde en /pedidos" curl -fsS -m 5 http://127.0.0.1:8080/pedidos
revisar "la API solo escucha en 127.0.0.1" solo_local
revisar "la base no publica puertos" sin_puertos
revisar "la red de datos es interna" red_interna
revisar "los datos estan en un volumen con nombre" volumen
revisar "las contrasenas no estan en el entorno" sin_claves
revisar "el usuario api no puede borrar pedidos" sin_permisos_de_mas

echo
echo "fallos: $fallos"
exit $((fallos > 0))
