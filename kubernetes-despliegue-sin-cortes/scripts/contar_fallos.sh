#!/usr/bin/env bash
#
# contar_fallos.sh - resume lo que ha visto el pod "cliente" en los últimos
# N segundos: cuántas peticiones, cuántas fallaron y qué versión contestó
#
# Uso: ./scripts/contar_fallos.sh [segundos]   (por defecto 60)
#
# El cliente hace unas cinco peticiones por segundo al Service "api" y escribe
# una línea por petición ("hh:mm:ss OK 1.1.0 api-xxxx" o "hh:mm:ss FALLO ...").
# Las horas del log son UTC, que es la zona del contenedor.
#
# Autor: Alvaro Blanco Garay

set -euo pipefail

segundos=${1:-60}
ns=tienda

if ! lineas=$(kubectl -n "$ns" logs cliente --since="${segundos}s" 2>&1); then
    echo "no se pudieron leer los logs del cliente: $lineas" >&2
    exit 2
fi

total=$(grep -cE ' (OK|FALLO) ' <<< "$lineas" || true)
fallos=$(grep -c ' FALLO ' <<< "$lineas" || true)

echo "últimos ${segundos}s: $total peticiones, $fallos fallidas"

echo "respuestas correctas por versión:"
grep ' OK ' <<< "$lineas" | awk '{print "  " $3}' | sort | uniq -c || true

if [ "$fallos" -gt 0 ]; then
    echo "primer fallo: $(grep -m1 ' FALLO ' <<< "$lineas")"
    echo "último fallo: $(grep ' FALLO ' <<< "$lineas" | tail -n1)"
    echo "tipos de error:"
    grep ' FALLO ' <<< "$lineas" | cut -d' ' -f3- | sort | uniq -c | sort -rn | head -n 5
fi
