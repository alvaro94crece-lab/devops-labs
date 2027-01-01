#!/usr/bin/env bash
#
# limpiar.sh - borra todo lo que crea el lab
#
# Uso: ./scripts/limpiar.sh            borra los namespaces tienda y heredado
#      ./scripts/limpiar.sh --cluster  además borra el clúster kind "tienda"
#
# Borrar un namespace borra todo lo que hay dentro (Deployments, pods,
# Services, ConfigMaps, Secrets), por eso el lab mete todo en uno.
#
# Autor: Alvaro Blanco Garay

set -uo pipefail

for ns in tienda heredado; do
    if kubectl get namespace "$ns" >/dev/null 2>&1; then
        kubectl delete namespace "$ns" --wait=true
    else
        echo "el namespace $ns no existe"
    fi
done

if [ "${1:-}" = "--cluster" ]; then
    kind delete cluster --name tienda
fi

echo "imágenes locales que puedes borrar a mano: docker rmi tienda-api:1.0.0 tienda-api:1.1.0 tienda-api:1.2.0"
