#!/usr/bin/env bash
#
# revisar_workflows.sh - pasa actionlint y zizmor a uno o varios workflows
#
# Uso: ./scripts/revisar_workflows.sh workflows/ci.yml [otro.yml ...]
#
# actionlint encuentra errores de sintaxis, expresiones mal escritas y fallos
# de shell en los "run". zizmor busca problemas de seguridad: permisos de mas,
# inyeccion de expresiones, disparadores peligrosos, acciones sin fijar...
# Sale con 1 si cualquiera de los dos encuentra algo.
#
# Autor: Alvaro Blanco Garay

set -uo pipefail

if [[ $# -eq 0 ]]; then
    echo "uso: $0 fichero.yml [...]" >&2
    exit 2
fi

for herramienta in actionlint zizmor; do
    if ! command -v "$herramienta" >/dev/null; then
        echo "falta $herramienta: pip install actionlint-py zizmor" >&2
        exit 2
    fi
done

config="$(dirname "$0")/../workflows/zizmor.yml"
resultado=0

for fichero in "$@"; do
    echo "== $fichero"
    if actionlint -no-color "$fichero" >/dev/null; then
        echo "   actionlint: sin errores"
    else
        echo "   actionlint: $(actionlint -no-color -oneline "$fichero" | wc -l) error(es)"
        resultado=1
    fi
    # --offline: no consulta la API de GitHub, asi funciona sin token
    if salida=$(zizmor --offline --no-progress --format plain --config "$config" "$fichero" 2>/dev/null); then
        echo "   zizmor: sin hallazgos"
    else
        # Resume cada hallazgo en una linea: nivel[regla]
        echo "   zizmor:"
        grep -Eo '^(error|warning|help|note)\[[a-z-]+\]' <<<"$salida" | sort | uniq -c |
            awk '{ printf "     %s x %s\n", $1, $2 }'
        resultado=1
    fi
done

exit "$resultado"
