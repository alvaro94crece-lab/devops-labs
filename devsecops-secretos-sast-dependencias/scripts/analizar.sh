#!/usr/bin/env bash
#
# analizar.sh - pasa los cinco análisis de seguridad a un repositorio
#
# Uso: ./scripts/analizar.sh RUTA_DEL_REPO
#
#   1. secretos     detect-secrets contra .secrets.baseline (ficheros actuales)
#   2. sast         bandit, falla con severidad media o alta
#   3. reglas       semgrep con las reglas propias de reglas-semgrep/
#   4. dependencias pip-audit sobre requirements.txt
#   5. dockerfile   checkov sobre el Dockerfile
#
# Ejecuta todos aunque falle alguno (para ver la foto completa de una vez) y
# al final imprime un resumen. Sale con 1 si ha fallado cualquiera. Es lo
# mismo que lanza el workflow de ejemplo-workflow/seguridad.yml.
#
# Autor: Alvaro Blanco Garay

set -uo pipefail   # sin -e a propósito: un análisis que falla no para los demás

if [[ $# -ne 1 || ! -d $1/.git ]]; then
    echo "uso: $0 RUTA_DEL_REPO" >&2
    exit 2
fi

LAB=$(cd "$(dirname "$0")/.." && pwd)
cd "$1" || exit 2

# Que ninguna herramienta llame a casa ni intente bajar nada que no sea
# imprescindible (en CI eso solo añade tiempo y puntos de fallo).
export SEMGREP_ENABLE_VERSION_CHECK=0 SEMGREP_SEND_METRICS=off BC_SKIP_MAPPING=TRUE

declare -A estado
orden=(secretos sast reglas dependencias dockerfile)

paso() {  # paso NOMBRE COMANDO...
    local nombre=$1
    shift
    echo
    echo "===== $nombre: $*"
    if "$@"; then
        estado[$nombre]=OK
    else
        estado[$nombre]=FALLA
    fi
}

secretos() {
    if [[ ! -f .secrets.baseline ]]; then
        echo "no hay .secrets.baseline"
        return 1
    fi
    # Todos los ficheros versionados, no solo los del último commit.
    git ls-files -z | xargs -0 detect-secrets-hook --no-verify --baseline .secrets.baseline
}

paso secretos     secretos
paso sast         bandit -q -r . -x ./tests --severity-level medium
paso reglas       semgrep scan --config "$LAB/reglas-semgrep/tienda.yml" --error --quiet --metrics=off .
paso dependencias pip-audit -r requirements.txt --no-deps --disable-pip --progress-spinner off
paso dockerfile   checkov -f Dockerfile --framework dockerfile --compact --quiet

echo
echo "===== resumen"
fallos=0
for n in "${orden[@]}"; do
    printf '%-13s %s\n' "$n" "${estado[$n]}"
    [[ ${estado[$n]} == OK ]] || fallos=$((fallos + 1))
done

if (( fallos > 0 )); then
    echo "$fallos análisis con fallos"
    exit 1
fi
echo "todo en orden"
