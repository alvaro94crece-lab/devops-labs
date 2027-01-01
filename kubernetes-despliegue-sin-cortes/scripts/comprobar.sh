#!/usr/bin/env bash
#
# comprobar.sh - revisa que la API de pedidos está desplegada como pide el lab
#
# Uso: ./scripts/comprobar.sh
#
# Lee el Deployment, el Service y el namespace "tienda" con kubectl y hace
# una petición real a través del Service desde el pod cliente. Sale con
# código 1 si alguna comprobación falla, así que sirve también en un pipeline.
#
# Autor: Alvaro Blanco Garay

set -uo pipefail

ns=tienda
fallos=0
ok()  { echo "OK   $1"; }
mal() { echo "MAL  $1"; fallos=$((fallos + 1)); }

# Atajo: jsonpath sobre el Deployment "api".
dep() { kubectl -n "$ns" get deployment api -o jsonpath="$1" 2>/dev/null; }

if ! kubectl -n "$ns" get deployment api >/dev/null 2>&1; then
    echo "MAL  no existe el Deployment api en el namespace $ns"
    exit 1
fi

# 1. Pod Security en el namespace
psa=$(kubectl get namespace "$ns" -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}')
if [ "$psa" = "restricted" ]; then
    ok "namespace con Pod Security restricted"
else
    mal "el namespace no aplica Pod Security restricted (tiene: '${psa:-nada}')"
fi

# 2. Réplicas disponibles
deseadas=$(dep '{.spec.replicas}')
disponibles=$(dep '{.status.availableReplicas}')
if [ "${disponibles:-0}" -ge 3 ] && [ "${disponibles:-0}" -eq "$deseadas" ]; then
    ok "$disponibles de $deseadas réplicas disponibles"
else
    mal "réplicas disponibles: ${disponibles:-0} de $deseadas"
fi

# 3. Imagen con versión fija
imagen=$(dep '{.spec.template.spec.containers[0].image}')
nombre=${imagen##*/}    # quita el registro y la ruta: queda nombre:etiqueta
if [[ "$nombre" != *:* ]]; then
    mal "imagen sin etiqueta (equivale a latest): $imagen"
elif [[ "$nombre" == *:latest ]]; then
    mal "imagen con latest: $imagen"
else
    ok "imagen con versión fija: $imagen"
fi

# 4. Las tres probes
for p in startupProbe readinessProbe livenessProbe; do
    if [ -n "$(dep "{.spec.template.spec.containers[0].$p}")" ]; then
        ok "tiene $p"
    else
        mal "le falta $p"
    fi
done

# 5. Recursos
req_cpu=$(dep '{.spec.template.spec.containers[0].resources.requests.cpu}')
req_mem=$(dep '{.spec.template.spec.containers[0].resources.requests.memory}')
lim_mem=$(dep '{.spec.template.spec.containers[0].resources.limits.memory}')
if [ -n "$req_cpu" ] && [ -n "$req_mem" ] && [ -n "$lim_mem" ]; then
    ok "requests ($req_cpu, $req_mem) y límite de memoria ($lim_mem)"
else
    mal "faltan requests o límite de memoria"
fi

# 6. Contenedor sin privilegios
ro=$(dep '{.spec.template.spec.containers[0].securityContext.readOnlyRootFilesystem}')
ape=$(dep '{.spec.template.spec.containers[0].securityContext.allowPrivilegeEscalation}')
if [ "$ro" = "true" ] && [ "$ape" = "false" ]; then
    ok "raíz en solo lectura y sin escalada de privilegios"
else
    mal "readOnlyRootFilesystem=$ro allowPrivilegeEscalation=$ape"
fi

# 7. Estrategia de actualización
mu=$(dep '{.spec.strategy.rollingUpdate.maxUnavailable}')
if [ "$mu" = "0" ]; then
    ok "maxUnavailable=0: nunca baja de $deseadas pods durante un rollout"
else
    mal "maxUnavailable=$mu: una actualización puede dejar menos pods de la cuenta"
fi

# 8. Endpoints listos detrás del Service
listos=$(kubectl -n "$ns" get endpointslices -l kubernetes.io/service-name=api \
    -o jsonpath='{range .items[*].endpoints[?(@.conditions.ready==true)]}{.addresses[0]}{"\n"}{end}' | grep -c . || true)
if [ "$listos" -ge 3 ]; then
    ok "el Service api tiene $listos endpoints listos"
else
    mal "el Service api solo tiene $listos endpoints listos"
fi

# 9. Petición real a través del Service
if resp=$(kubectl -n "$ns" exec cliente -- wget -q -T 2 -O - http://api/cgi-bin/pedidos 2>&1); then
    ok "respuesta por el Service: $resp"
else
    mal "no responde por el Service: $resp"
fi

# 10. Historial para poder volver atrás
revs=$(kubectl -n "$ns" get rs -l app.kubernetes.io/name=tienda-api --no-headers 2>/dev/null | wc -l)
if [ "$revs" -ge 2 ]; then
    ok "$revs ReplicaSets guardados: hay a qué volver con rollout undo"
else
    mal "solo hay $revs ReplicaSet: no hay versión anterior a la que volver"
fi

echo
if [ "$fallos" -eq 0 ]; then
    echo "todo correcto"
else
    echo "$fallos comprobaciones fallidas"
    exit 1
fi
