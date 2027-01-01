# Solución: Kubernetes, la API de pedidos en un Deployment que se actualiza sin cortes

## 1. ¿Por qué el Pod heredado sale `1/1 Running` si rechaza conexiones?

Porque sin readiness probe Kubernetes no tiene otra información que el estado del proceso. `Running` significa que el contenedor se ha creado y su proceso principal está en marcha, y `1/1` que ese contenedor se considera listo, cosa que sin probe ocurre en cuanto arranca. Durante los diez segundos que la API pasa cargando la caché el puerto 8080 no está abierto, pero nadie se lo pregunta.

Esto no es un problema del Pod suelto en sí: el Deployment del paso 5 tiene el mismo defecto, y por eso pierde peticiones cuando el ReplicaSet crea un pod nuevo. La readiness probe es la forma de decirle a Kubernetes qué significa "listo" para tu aplicación.

## 2. ¿Quién recrea el pod del Deployment y cómo sabe cuántos tiene que haber?

El controlador de ReplicaSets, que corre dentro de `kube-controller-manager`. Cada ReplicaSet tiene un número deseado (`spec.replicas`, que le pone el Deployment) y un selector de etiquetas. El controlador cuenta sin parar los pods que casan con el selector y, si hay menos, crea los que faltan a partir de la plantilla. Se ve en los eventos: `SuccessfulCreate ... replicaset-controller`.

El Pod suelto no tiene dueño (su `metadata.ownerReferences` está vacío), así que nadie lo echa de menos. Es el modelo declarativo de Kubernetes: no das órdenes ("arranca este contenedor") sino que describes un estado ("quiero tres de estos") y unos controladores trabajan para que la realidad coincida.

## 3. ¿Por qué sin probes tardó 3 segundos con 35 fallos y con probes 45 segundos sin ninguno?

En los dos casos la estrategia es `RollingUpdate` y en los dos casos Kubernetes espera a que un pod nuevo esté **disponible** antes de borrar uno viejo. Lo que cambia es cuándo se considera disponible:

- Sin readiness probe, un pod está listo en cuanto arranca su proceso. El rollout cambió los tres pods en cadena en menos de tres segundos, y durante los diez que tardaban en cargar la caché el Service solo tenía pods que rechazaban conexiones.
- Con readiness probe, un pod nuevo no está listo hasta que `/cgi-bin/listo` contesta 200, y además `minReadySeconds: 5` le exige aguantar cinco segundos así. Con `maxSurge: 1` y `maxUnavailable: 0` siempre hay tres pods listos atendiendo, y solo se quita un viejo cuando ya hay un nuevo en su lugar.

Hay una tercera pieza, el `preStop`. Al borrar un pod, el kubelet le manda la señal de parada y, a la vez y por otro camino, el controlador de endpoints lo quita del EndpointSlice, y cada kube-proxy actualiza sus reglas cuando se entera. Sin la espera, el proceso podría pararse antes de que todos los nodos hayan dejado de enviarle conexiones. El reto 2 sirve para ver cuánto importa en tu clúster (con un solo nodo suele importar poco; con muchos nodos, más).

## 4. ¿Por qué readiness y liveness miran cosas distintas?

Porque responden a preguntas distintas y sus consecuencias también lo son:

- Readiness: "¿puedo mandarte tráfico ahora?". Si falla, el pod sale del Service y vuelve a entrar cuando se recupere. No se reinicia nada. Aquí sí tiene sentido mirar dependencias que la aplicación necesita para trabajar, como la configuración de la base de datos.
- Liveness: "¿estás colgado sin remedio?". Si falla, el kubelet mata el contenedor y lo arranca otra vez. Solo debe fallar cuando reiniciar arregla el problema, es decir, cuando el propio proceso está mal.

Si la liveness comprobara la base de datos, una caída de la base de datos haría que el kubelet reiniciara todos los pods de la API a la vez, una y otra vez, sin arreglar nada. Los pods entrarían en `CrashLoopBackOff` con esperas cada vez más largas entre reinicios y, cuando la base de datos volviera, la API tardaría en recuperarse más de lo necesario. El reto 3 lo reproduce con la 1.2.0: el pod nuevo se reinicia en bucle en lugar de quedarse quieto esperando configuración.

La startup probe es la tercera pieza: protege el arranque lento. Sin ella habría que darle a la liveness un `initialDelaySeconds` grande, que también retrasaría la detección de cuelgues durante toda la vida del pod.

## 5. ¿Qué paró la 1.2.0 y qué no hace `progressDeadlineSeconds`?

La paró la readiness probe junto con `maxUnavailable: 0`. El pod de la 1.2.0 arrancó, pasó la startup probe, pero `/cgi-bin/listo` devolvía 503 porque le faltaba `DB_URL`. Un pod que no está listo no entra en el Service (ninguna petición llegó a él) y no cuenta como disponible, así que Kubernetes no podía quitar ningún pod de la 1.1.0. El rollout se quedó congelado con tres pods viejos sirviendo y uno nuevo parado.

`progressDeadlineSeconds` solo **marca** el rollout como fallido: pone la condición `Progressing=False` con motivo `ProgressDeadlineExceeded` y hace que `kubectl rollout status` salga con error. No deshace nada, no borra el pod nuevo ni vuelve a la versión anterior. Eso lo decide una persona con `rollout undo` o un pipeline que, al ver el error de `rollout status`, lanza el undo. Herramientas como Argo Rollouts o Flagger sí hacen rollback automático basándose en métricas.

## 6. Después del `rollout undo`, ¿qué dice el repositorio?

`k8s/30-deployment.yaml` dice `tienda-api:1.0.0`, y en el clúster corre la 1.1.0, que llegó con `kubectl set image`. Además el ConfigMap del clúster tiene `NOMBRE_TIENDA: tienda-rebajas` desde el paso 11, y el del repositorio no. Es drift: el repositorio ya no describe lo que hay desplegado.

El problema es práctico. El siguiente que haga `kubectl apply -f k8s/` devolverá la API a la 1.0.0 y el nombre a `tienda-demo` sin querer, y nadie puede reconstruir el entorno desde Git. `set image`, `patch` y `rollout undo` son útiles para aprender y para una emergencia, pero el cambio bueno es editar el fichero, revisarlo en una PR y aplicarlo. GitOps (Argo CD, Flux) lleva eso al extremo: un agente en el clúster aplica lo que hay en Git y avisa si alguien cambia algo a mano.

## 7. ¿Está cifrado el Secret?

No. El campo `data` de un Secret está en base64, que es una codificación reversible: `base64 -d` lo devuelve tal cual, como se ve en el paso 4. Lo que diferencia un Secret de un ConfigMap es que se puede limitar con RBAC por separado, que kubectl no lo enseña en `describe`, que el kubelet lo monta en memoria (tmpfs) y no en disco, y que el clúster puede cifrarlo en etcd si se configura `EncryptionConfiguration` (en los Kubernetes gestionados suele ir activado con una clave del proveedor).

Por eso en el lab el valor no está en el repositorio, se monta como fichero en lugar de variable de entorno, y en producción lo normal es que venga de un gestor externo (Vault, AWS Secrets Manager o Azure Key Vault) a través de External Secrets Operator o del CSI Secrets Store driver.

## Retos

**1. Arreglar la 1.2.0.** Primero el ConfigMap y después la imagen. `DB_URL` no molesta a la 1.1.0, que sigue leyendo `DB_HOST`, y los pods nuevos de la 1.2.0 leen el ConfigMap al crearse, así que ya la encuentran:

```bash
kubectl -n tienda patch configmap api-config --type merge \
  -p '{"data":{"DB_URL":"postgresql://postgres.tienda.svc.cluster.local:5432/pedidos"}}'
kubectl -n tienda set image deployment/api api=tienda-api:1.2.0
kubectl -n tienda rollout status deployment/api
./scripts/contar_fallos.sh 60
```

```
deployment "api" successfully rolled out
últimos 60s: 294 peticiones, 0 fallidas
respuestas correctas por versión:
    185   1.1.0
    109   1.2.0
```

Al revés (imagen primero) se repetiría el paso 9, y añadir después la variable no bastaría: los pods de la 1.2.0 ya creados no la verían hasta recrearlos. Cuando una versión cambia su configuración, la configuración nueva tiene que ser compatible con la versión vieja y desplegarse antes. Cuando ya nadie use `DB_HOST`, se quita en un tercer cambio.

**2. Sin `preStop`.** En un clúster de un nodo la diferencia es pequeña y puede no aparecer en una sola prueba. Si aparecen fallos, serán `Connection refused` puntuales en el momento en que se borra cada pod viejo: peticiones que kube-proxy todavía mandaba a un pod que ya se había parado.

**3. Liveness sobre `/cgi-bin/listo`.** El pod de la 1.2.0 falla la liveness tres veces, el kubelet lo reinicia, vuelve a fallar, y entra en `CrashLoopBackOff` con el contador de reinicios subiendo. El resultado para la tienda es el mismo (el rollout no avanza), pero se pierde la información útil: en lugar de un pod quieto diciendo "me falta DB_URL", tienes uno que se reinicia sin parar.

**4. Sin startup probe y con arranque de 20 segundos.** La liveness empieza a preguntar en cuanto arranca el contenedor. El puerto no se abre hasta pasados 20 segundos, así que a los 4 (dos fallos cada 2 segundos) el kubelet mata el contenedor y lo vuelve a arrancar, que empieza a cargar la caché desde cero. No llega nunca. Tras varios reinicios el pod pasa a `CrashLoopBackOff`: el kubelet espera cada vez más entre intentos (10 s, 20 s, 40 s... hasta 5 minutos) para no machacar el nodo. Con `maxUnavailable: 0` el rollout se para y los pods viejos siguen atendiendo. Es el caso que resuelve la startup probe: tolerancia larga al arrancar y detección rápida de cuelgues después.

**5. PodDisruptionBudget.** Con `minAvailable: 2`, `kubectl drain` desaloja los pods de uno en uno y espera a que el Deployment tenga otra vez dos listos antes de seguir. Si solo hay un nodo trabajador, el drain se queda esperando porque los pods no tienen otro sitio donde ir. Protege de las interrupciones voluntarias (mantenimiento, actualizaciones del clúster), no de la caída de un nodo.

**6. Kustomize con `configMapGenerator`.** El generador crea el ConfigMap con un sufijo que es un hash del contenido (`api-config-7h2k9m...`) y reescribe la referencia en el Deployment. Cambiar un valor cambia el nombre, el nombre forma parte de la plantilla del pod, y la plantilla distinta dispara un rollout normal.
