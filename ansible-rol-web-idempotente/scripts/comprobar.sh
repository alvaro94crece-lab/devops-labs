#!/usr/bin/env bash
#
# comprobar.sh - revisa que los dos servidores están como deben
#
# Uso: ./scripts/comprobar.sh
#
# Mira desde fuera (curl a los puertos publicados) y desde dentro (ansible
# ad-hoc), y termina lanzando site.yml en modo --check para confirmar que
# no queda nada por cambiar. Sale con código 1 si algo falla.
#
# Autor: Alvaro Blanco Garay

set -uo pipefail

cd "$(dirname "$0")/.." || exit 1

fallos=0
ok()  { echo "OK   $1"; }
mal() { echo "MAL  $1"; fallos=$((fallos + 1)); }

for par in web1:8081 web2:8082; do
    host=${par%%:*}
    puerto=${par##*:}
    cabeceras=$(curl -s -D - -o /dev/null "http://127.0.0.1:$puerto/salud")

    if grep -q '^HTTP/1.1 200' <<< "$cabeceras"; then
        ok "$host responde en /salud"
    else
        mal "$host no responde en /salud"
    fi

    if grep -qi "^X-Servidor: $host" <<< "$cabeceras"; then
        ok "$host se identifica en X-Servidor"
    else
        mal "$host no manda X-Servidor"
    fi

    # Con server_tokens off la cabecera queda en "Server: nginx", sin versión.
    if grep -qiE '^Server: nginx/[0-9]' <<< "$cabeceras"; then
        mal "$host enseña la versión de nginx"
    else
        ok "$host no enseña la versión de nginx"
    fi
done

# Una sola línea server_tokens en cada nginx.conf (el script viejo las duplicaba).
if ansible web -b -m ansible.builtin.shell \
    -a "test \$(grep -c '^[[:space:]]*server_tokens' /etc/nginx/nginx.conf) -eq 1" \
    >/dev/null 2>&1; then
    ok "una sola directiva server_tokens en cada servidor"
else
    mal "server_tokens falta o está repetida en algún servidor"
fi

# El fichero con la clave solo lo puede leer root.
if ansible web -b -m ansible.builtin.shell \
    -a "test \$(stat -c %a /etc/nginx/snippets/tienda-api.conf) = 600" \
    >/dev/null 2>&1; then
    ok "la clave de la API tiene permisos 600"
else
    mal "la clave de la API no tiene permisos 600 o no existe"
fi

# Idempotencia: en modo --check no debe quedar ningún cambio pendiente.
resumen=$(ansible-playbook site.yml --check 2>&1 | grep -E '^web[12] +:')
if [[ -n $resumen ]] && ! grep -qvE 'changed=0 .*failed=0' <<< "$resumen"; then
    ok "site.yml no tiene cambios pendientes en ningún servidor"
else
    mal "site.yml tiene cambios pendientes o fallos:"
    echo "$resumen"
fi

echo
echo "fallos: $fallos"
[[ $fallos -eq 0 ]]
