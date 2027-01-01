# Imagen de la API de pedidos del lab. Es deliberadamente mínima: busybox trae
# un servidor web (httpd) capaz de ejecutar CGI, y con eso basta para simular
# una API con tiempo de arranque, health checks y versiones.
FROM busybox:1.36

ARG VERSION=1.0.0
ENV VERSION=${VERSION}

# --chmod pone los permisos al copiar, sin una capa RUN aparte.
COPY --chmod=0755 arrancar.sh /arrancar.sh
COPY --chmod=0755 www/ /www/

# 65534 es nobody. Kubernetes comprobará además runAsNonRoot.
USER 65534:65534
EXPOSE 8080
ENTRYPOINT ["/arrancar.sh"]
