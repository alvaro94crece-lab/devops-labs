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

REMOTO=/tmp/lab-git/remoto/web-tienda.git
fallos=0

if [[ ! -d $REMOTO ]]; then
    echo "no existe $REMOTO (lanza antes ./scripts/preparar.sh)" >&2
    exit 1
fi

ok() { echo "OK     $1"; }
fallo() { echo "FALLO  $1"; fallos=$((fallos + 1)); }

conf() { git -C "$REMOTO" show main:nginx/tienda.conf 2>/dev/null; }
hay_en_conf() { conf | grep -qF -- "$1"; }

if test -x "$REMOTO/hooks/pre-receive"; then ok "hook pre-receive instalado y ejecutable"; else fallo "hook pre-receive instalado y ejecutable"; fi

if hay_en_conf "www.tienda.example.com"; then ok "el commit de Ana (www) esta en main"; else fallo "el commit de Ana (www) esta en main"; fi

if git -C "$REMOTO" grep -q -- "--exclude .git" main -- desplegar.sh; then ok "el commit de Bruno (--exclude) en main"; else fallo "el commit de Bruno (--exclude) en main"; fi

if hay_en_conf "X-Content-Type-Options"; then ok "cabeceras de seguridad en main"; else fallo "cabeceras de seguridad en main"; fi

if hay_en_conf "expires 7d"; then ok "cache de estaticos en main"; else fallo "cache de estaticos en main"; fi

if hay_en_conf "listen 80;"; then ok "nginx vuelve a escuchar en el 80"; else fallo "nginx vuelve a escuchar en el 80"; fi

if ! git -C "$REMOTO" grep -qE '^(<<<<<<<|>>>>>>>|\|\|\|\|\|\|\|)' main; then ok "sin marcas de conflicto en main"; else fallo "sin marcas de conflicto en main"; fi

# Un merge tiene dos padres: rev-list --parents saca el commit y sus padres
padres=$(git -C "$REMOTO" rev-list --no-walk --parents main | wc -w)
if (( padres == 3 )); then ok "el ultimo commit de main es un merge"; else fallo "el ultimo commit de main es un merge"; fi

if [[ $(git -C "$REMOTO" for-each-ref --format='%(refname)' refs/heads/) == refs/heads/main ]]; then ok "ramas de feature borradas del remoto"; else fallo "ramas de feature borradas del remoto"; fi

echo
if (( fallos == 0 )); then
    echo "todo correcto"
else
    echo "$fallos comprobaciones fallidas"
fi
exit $(( fallos > 0 ))
