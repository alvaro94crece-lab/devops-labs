#!/usr/bin/env bash
#
# construir_imagenes.sh - construye las tres versiones de tienda-api y las
# mete en el clúster de pruebas
#
# Uso: ./scripts/construir_imagenes.sh [kind|k3s|minikube]   (por defecto kind)
#
# Las imágenes no se suben a ningún registro. Cada tipo de clúster tiene su
# forma de cargar una imagen local:
#   kind      kind load docker-image (la copia dentro del nodo, que es un contenedor)
#   k3s       docker save | k3s ctr images import (al containerd de k3s)
#   minikube  minikube image load
# Por eso los manifiestos usan imagePullPolicy: IfNotPresent: si pusieran
# Always, el nodo intentaría descargarla de Docker Hub y fallaría.
#
# Autor: Alvaro Blanco Garay

set -euo pipefail

cd "$(dirname "$0")/.." || exit 1

destino=${1:-kind}
versiones=(1.0.0 1.1.0 1.2.0)

for v in "${versiones[@]}"; do
    echo "== construyendo tienda-api:$v"
    docker build -q --build-arg VERSION="$v" -t "tienda-api:$v" app/
done

for v in "${versiones[@]}"; do
    echo "== cargando tienda-api:$v en $destino"
    case "$destino" in
        kind)     kind load docker-image --name tienda "tienda-api:$v" ;;
        k3s)      docker save "tienda-api:$v" | sudo k3s ctr images import - ;;
        minikube) minikube image load "tienda-api:$v" ;;
        *)        echo "destino desconocido: $destino (usa kind, k3s o minikube)" >&2; exit 2 ;;
    esac
done

echo "imágenes listas: ${versiones[*]}"
