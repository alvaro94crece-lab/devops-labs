#!/usr/bin/env bash
#
# comprobar.sh - revisa el estado final del repositorio remoto del lab
#
# Mira la rama main de /tmp/lab-git/remoto/web-tienda.git (lo que estaria
# en GitHub) y comprueba que se ha llegado a donde pide el README.
#
#   ./scripts/comprobar.sh
#
# Autor: Alvaro Blanco Garay

# Las funciones de abajo se llaman a traves de comprobar(), y shellcheck
# no lo ve: cree que no se usan.
# shellcheck disable=SC2317

REMOTO=/tmp/lab-git/remoto/web-tienda.git
fallos=0

if [[ ! -d $REMOTO ]]; then
    echo "no existe $REMOTO (lanza antes ./scripts/preparar.sh)" >&2
    exit 1
fi

comprobar() {
    # comprobar "descripcion" comando...
    local desc=$1
    shift
    if "$@" > /dev/null 2>&1; then
        echo "OK     $desc"
    else
        echo "FALLO  $desc"
        fallos=$((fallos + 1))
    fi
}

conf() { git -C "$REMOTO" show main:nginx/tienda.conf; }
hay_en_conf() { conf | grep -qF -- "$1"; }
sin_marcas() { ! git -C "$REMOTO" grep -qE '^(<<<<<<<|>>>>>>>|\|\|\|\|\|\|\|)' main; }
ultimo_es_merge() { (( $(git -C "$REMOTO" rev-list --no-walk --parents main | wc -w) == 3 )); }
solo_main() { [[ $(git -C "$REMOTO" for-each-ref --format='%(refname)' refs/heads/) == refs/heads/main ]]; }

comprobar "hook pre-receive instalado y ejecutable"   test -x "$REMOTO/hooks/pre-receive"
comprobar "el commit de Ana (www) esta en main"       hay_en_conf "www.tienda.example.com"
comprobar "el commit de Bruno (--exclude) en main"    git -C "$REMOTO" grep -q -- "--exclude .git" main -- desplegar.sh
comprobar "cabeceras de seguridad en main"            hay_en_conf "X-Content-Type-Options"
comprobar "cache de estaticos en main"                hay_en_conf "expires 7d"
comprobar "nginx vuelve a escuchar en el 80"          hay_en_conf "listen 80;"
comprobar "sin marcas de conflicto en main"           sin_marcas
comprobar "el ultimo commit de main es un merge"      ultimo_es_merge
comprobar "ramas de feature borradas del remoto"      solo_main

echo
if (( fallos == 0 )); then
    echo "todo correcto"
else
    echo "$fallos comprobaciones fallidas"
fi
exit $(( fallos > 0 ))
