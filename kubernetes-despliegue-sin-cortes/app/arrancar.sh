#!/bin/sh
#
# arrancar.sh - punto de entrada de la imagen tienda-api
#
# Simula una API que tarda en estar lista: antes de abrir el puerto "carga la
# caché" durante ARRANQUE_SEG segundos. Después arranca el httpd de busybox.
#
# Ojo con el PID 1: el kernel no aplica la acción por defecto de SIGTERM al
# PID 1 de un namespace, así que un proceso que no instala su propio manejador
# (el httpd de busybox no lo hace) ignora el SIGTERM de Kubernetes y el pod se
# queda en Terminating hasta que llega el SIGKILL. Por eso el shell se queda
# como PID 1, atrapa la señal y para el httpd él mismo.
#
# Variables:
#   ARRANQUE_SEG  segundos de calentamiento (por defecto 10)
#   PUERTO        puerto en el que escucha (por defecto 8080)
#
# Autor: Alvaro Blanco Garay

set -eu

ARRANQUE_SEG=${ARRANQUE_SEG:-10}
PUERTO=${PUERTO:-8080}

echo "tienda-api $VERSION: cargando caché (${ARRANQUE_SEG}s)"
sleep "$ARRANQUE_SEG"

# /tmp es el único sitio donde se escribe. En Kubernetes es un emptyDir,
# porque el sistema de ficheros raíz del contenedor va en solo lectura.
rm -f /tmp/bloqueado

echo "tienda-api $VERSION: escuchando en :$PUERTO"
httpd -f -p "$PUERTO" -h /www &
pid=$!

parar() {
    echo "tienda-api $VERSION: SIGTERM recibido, parando"
    kill "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
    exit 0
}
trap parar TERM INT

wait "$pid"
