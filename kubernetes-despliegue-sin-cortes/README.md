# Kubernetes: la API de pedidos en un Deployment que se actualiza sin cortes

La API de pedidos de la tienda ya corre en Kubernetes, pero cada actualización deja a los clientes unos segundos sin servicio y la última versión rota no se pudo quitar de en medio. En este lab se pasa de un Pod suelto a un Deployment con probes, recursos, contenedor sin privilegios y actualización progresiva, y se mide con un cliente que hace cinco peticiones por segundo cuántas fallan en cada caso. Al final se despliega una versión rota a propósito y se vuelve atrás con `rollout undo`.

Nivel: intermedio. Hace falta saber qué es un contenedor y haber construido alguna imagen (el lab [dockerfile-imagen-pequena-segura](../dockerfile-imagen-pequena-segura/README.md) viene bien). No hace falta haber tocado Kubernetes: cada objeto se explica cuando aparece.

## El escenario

La tienda online ficticia de los labs anteriores tiene un clúster de pruebas donde un compañero dejó la API de pedidos con `heredado/api-pod.yaml`: un Pod con la configuración escrita dentro, sin health checks y sin límites. Desde entonces:

- el nodo se reinició por una actualización del sistema y la API no volvió hasta que alguien la lanzó a mano;
- se pasó a un Deployment de tres réplicas (`heredado/deployment-sin-probes.yaml`), y cada actualización sigue provocando una ráfaga de errores que los clientes notan;
- la versión 1.2.0 se desplegó un viernes, no funcionaba y nadie supo volver a la anterior sin reconstruir la imagen.

La API tarda unos diez segundos en arrancar porque carga una caché antes de abrir el puerto. Es una imagen de juguete construida sobre busybox, pero se comporta como muchas APIs reales: el proceso existe mucho antes de poder atender.

Preguntas (respuestas en [SOLUCION.md](SOLUCION.md)):

1. En el paso 2 el Pod heredado sale `1/1 Running` a los 4 segundos, pero rechaza conexiones. ¿Por qué Kubernetes lo da por listo?
2. Al borrar el Pod heredado no vuelve; al borrar uno del Deployment aparece otro en un segundo. ¿Quién lo crea y cómo sabe cuántos tiene que haber?
3. La actualización a 1.1.0 sin probes terminó en menos de 3 segundos con 35 peticiones fallidas. Con probes tardó 45 segundos y no falló ninguna. ¿Qué cambia exactamente?
4. ¿Por qué la readiness y la liveness miran cosas distintas? ¿Qué pasaría si la liveness comprobara la conexión con la base de datos?
5. La 1.2.0 "falla" el rollout, pero la tienda no pierde ni una petición. ¿Qué la para? ¿Qué **no** hace `progressDeadlineSeconds`?
6. Después del `rollout undo`, ¿qué versión dice el repositorio que está desplegada? ¿Por qué es un problema?
7. ¿Está cifrado el Secret `api-secreto`?

## Requisitos

- Linux, macOS o WSL2 con Docker Engine (o Docker Desktop).
- [kind](https://kind.sigs.k8s.io/) 0.20 o posterior, que monta un clúster de Kubernetes dentro de un contenedor de Docker. Valen también minikube o k3s; el script de imágenes acepta los tres.
- `kubectl` 1.29 o posterior.
- Opcional: [kubeconform](https://github.com/yannh/kubeconform) para validar los manifiestos antes de aplicarlos (paso 7).
- Unos 2 GB de RAM libres. No hace falta cuenta en ningún proveedor ni registro de imágenes: todo se queda en tu máquina.

Sobre las salidas: son de una ejecución real con k3s v1.32.3 de un solo nodo (se llama `vm`), kubectl 1.32 y kubeconform 0.6.7. La máquina de pruebas no tenía acceso a Docker Hub, así que la imagen `busybox:1.36` se cargó desde el paquete de imágenes sin conexión de k3s. Con kind el nodo se llamará `tienda-control-plane`, y cambiarán las IPs, los sufijos de los pods y los tiempos; el número de fallos de cada paso puede variar en unas pocas peticiones, pero la diferencia entre "con probes" y "sin probes" sale igual. Las horas de los logs del cliente están en UTC.

## Qué hay en la carpeta

| Fichero | Para qué |
|---|---|
| `app/` | La imagen `tienda-api`: `Dockerfile`, `arrancar.sh` y los CGI de `www/cgi-bin/` (`pedidos`, `listo`, `vivo` y `bloquear`). |
| `heredado/api-pod.yaml` | El Pod suelto del compañero. |
| `heredado/deployment-sin-probes.yaml` | El Deployment de tres réplicas sin probes, para medir el corte. |
| `k8s/00-namespace.yaml` | Namespace `tienda` con Pod Security en modo `restricted`. |
| `k8s/10-configmap.yaml` | La configuración de la API. |
| `k8s/30-deployment.yaml` | El Deployment bueno, comentado línea a línea. |
| `k8s/40-service.yaml` | El Service `api` delante de los pods. |
| `k8s/50-cliente-trafico.yaml` | Un pod que llama a la API cinco veces por segundo y apunta el resultado. |
| `scripts/construir_imagenes.sh` | Construye las versiones 1.0.0, 1.1.0 y 1.2.0 y las carga en el clúster. |
| `scripts/contar_fallos.sh` | Resume los logs del cliente: peticiones, fallos y versión que contestó. |
| `scripts/comprobar.sh` | Diez comprobaciones del estado final. |
| `scripts/limpiar.sh` | Borra los namespaces y, si se le pide, el clúster. |

El Secret no está en la carpeta a propósito: se crea con un comando en el paso 4, para que no acabe ningún valor en Git.

## Pasos

Todos los comandos se lanzan desde la carpeta del lab.

### 1. El clúster y las imágenes

```bash
kind create cluster --name tienda
kubectl get nodes
./scripts/construir_imagenes.sh kind
```

`kind create cluster` arranca un contenedor que hace de nodo con todo el plano de control dentro y deja `kubectl` apuntando a él (contexto `kind-tienda`). Tarda un minuto la primera vez porque descarga la imagen del nodo.

El script construye tres versiones de la misma imagen, cambiando solo la variable `VERSION`, y las mete en el nodo. No hay registro: kind copia la imagen dentro de su contenedor con `kind load docker-image`. Por eso todos los manifiestos llevan `imagePullPolicy: IfNotPresent`; con `Always` el nodo intentaría descargar `tienda-api` de Docker Hub y el pod se quedaría en `ErrImagePull`. Si usas k3s, lanza el script con `k3s` y él usará `k3s ctr images import`.

Antes de seguir, mira `app/Dockerfile` y `app/arrancar.sh`. La imagen corre como `nobody`, espera `ARRANQUE_SEG` segundos antes de abrir el puerto 8080 y tiene cuatro rutas:

- `/cgi-bin/pedidos`: la "API", devuelve la versión y el pod que contesta.
- `/cgi-bin/vivo`: contesta si el proceso no está colgado.
- `/cgi-bin/listo`: contesta 200 solo si tiene la configuración de base de datos que pide su versión.
- `/cgi-bin/bloquear`: deja el pod colgado, para el paso 10.

Hay un detalle en `arrancar.sh` que merece la pena: el httpd de busybox no instala manejador para SIGTERM, y el kernel no aplica la acción por defecto de una señal al PID 1 de un contenedor. Si el httpd fuera el PID 1, ignoraría el aviso de parada de Kubernetes y cada pod tardaría 30 segundos en borrarse, hasta el SIGKILL. Por eso el shell se queda como PID 1 con un `trap`.

### 2. El Pod heredado

Se prueba en un namespace aparte, `heredado`, para no mezclarlo con lo demás:

```bash
kubectl create namespace heredado
kubectl apply -n heredado -f heredado/api-pod.yaml
sleep 4; kubectl get pod -n heredado
kubectl exec -n heredado api-pedidos -- wget -qO- -T 2 http://127.0.0.1:8080/cgi-bin/pedidos
```

```
NAME          READY   STATUS    RESTARTS   AGE
api-pedidos   1/1     Running   0          4s
wget: can't connect to remote host (127.0.0.1): Connection refused
command terminated with exit code 1
```

`1/1` quiere decir "un contenedor listo de uno". Sin readiness probe, Kubernetes considera listo un contenedor en cuanto su proceso ha arrancado, y no tiene forma de saber que la API todavía está cargando. Diez segundos después la misma orden sí contesta:

```
{"version":"1.0.0","pod":"api-pedidos","tienda":"tienda-demo","pedidos_pendientes":0}
```

Dos cosas más:

```bash
kubectl get pod -n heredado api-pedidos -o jsonpath='{.status.qosClass}{"\n"}'
kubectl delete pod -n heredado api-pedidos
kubectl get pods -n heredado
```

```
BestEffort
pod "api-pedidos" deleted
No resources found in heredado namespace.
```

`BestEffort` es la clase de calidad de servicio de un pod sin `requests` ni `limits`: el scheduler no le reserva nada y, si el nodo se queda sin memoria, es de los primeros que se matan. Y un Pod suelto no tiene a nadie que lo vigile. Si se borra, o si se va el nodo, se acabó. Eso es lo que pasó tras el reinicio del escenario.

### 3. Un namespace que no admite cualquier cosa

```bash
kubectl apply -f k8s/00-namespace.yaml
kubectl get namespace tienda --show-labels
kubectl apply -n tienda -f heredado/api-pod.yaml
```

```
NAME     STATUS   AGE   LABELS
tienda   Active   0s    kubernetes.io/metadata.name=tienda,pod-security.kubernetes.io/enforce-version=latest,pod-security.kubernetes.io/enforce=restricted
Error from server (Forbidden): error when creating "heredado/api-pod.yaml": pods "api-pedidos" is forbidden: violates PodSecurity "restricted:latest": allowPrivilegeEscalation != false (container "api" must set securityContext.allowPrivilegeEscalation=false), unrestricted capabilities (container "api" must set securityContext.capabilities.drop=["ALL"]), runAsNonRoot != true (pod or container "api" must set securityContext.runAsNonRoot=true), seccompProfile (pod or container "api" must set securityContext.seccompProfile.type to "RuntimeDefault" or "Localhost")
```

La etiqueta `pod-security.kubernetes.io/enforce=restricted` activa Pod Security Admission, que viene de serie en Kubernetes desde la 1.25. Al crear un pod en este namespace, el API server lo compara con el perfil `restricted` y lo rechaza si no cumple. El mensaje es una lista de lo que falta, y se arregla con el `securityContext` que verás en el paso 7.

Ojo: la imagen ya corre como `nobody` (el paso 2 lo podrías comprobar con `id`), pero eso no basta. El perfil exige que el manifiesto lo **declare** con `runAsNonRoot: true`, porque así el kubelet se niega a arrancar el contenedor si algún día alguien cambia la imagen y vuelve a root. Si aplicas esto en un clúster que ya tiene cargas, empieza con `warn` en vez de `enforce`: solo avisa y te deja ver qué rompería.

### 4. La configuración fuera de la imagen

```bash
kubectl apply -f k8s/10-configmap.yaml
kubectl -n tienda create secret generic api-secreto --from-literal=API_TOKEN="$(openssl rand -hex 16)"
kubectl -n tienda describe secret api-secreto
```

```
configmap/api-config created
secret/api-secreto created
Name:         api-secreto
Namespace:    tienda
...
Type:  Opaque

Data
====
API_TOKEN:  32 bytes
```

El ConfigMap guarda lo que en el Pod heredado estaba escrito a mano: nombre de la tienda, host de la base de datos y segundos de arranque. Los pods lo leerán como variables de entorno con `envFrom`, así que la misma imagen vale para pruebas y producción cambiando solo este objeto.

El Secret se crea desde la línea de comandos para que el valor no pase por ningún fichero del repositorio. `describe` no enseña el contenido, pero eso es cortesía de kubectl:

```bash
kubectl -n tienda get secret api-secreto -o jsonpath='{.data.API_TOKEN}'; echo
kubectl -n tienda get secret api-secreto -o jsonpath='{.data.API_TOKEN}' | base64 -d; echo
```

```
NmEyNzJmYjA2YWFiMzQxMDg0MGE3Y2JiMzI2ZjI5ZDY=
6a272fb06aab3410840a7cbb326f29d6
```

Base64 no es cifrado. Cualquiera con permiso `get` sobre Secrets en el namespace lo lee, y en etcd se guarda tal cual salvo que el clúster tenga activado el cifrado en reposo. Lo que protege un Secret es el RBAC y, en serio, un gestor externo (Vault, Secrets Manager con External Secrets). Tu valor será otro: lo genera `openssl`.

### 5. Tres réplicas sin probes, y un Service delante

```bash
kubectl apply -f heredado/deployment-sin-probes.yaml -f k8s/40-service.yaml -f k8s/50-cliente-trafico.yaml
sleep 25
kubectl -n tienda get deployment,replicaset,pods -o wide
```

```
NAME                  READY   UP-TO-DATE   AVAILABLE   AGE   CONTAINERS   IMAGES             SELECTOR
deployment.apps/api   3/3     3            3           26s   api          tienda-api:1.0.0   app.kubernetes.io/name=tienda-api

NAME                             DESIRED   CURRENT   READY   AGE   CONTAINERS   IMAGES             SELECTOR
replicaset.apps/api-5c47cbc794   3         3         3       26s   api          tienda-api:1.0.0   app.kubernetes.io/name=tienda-api,pod-template-hash=5c47cbc794

NAME                       READY   STATUS    RESTARTS   AGE   IP           NODE   NOMINATED NODE   READINESS GATES
pod/api-5c47cbc794-fvjfn   1/1     Running   0          25s   10.42.0.64   vm     <none>           <none>
pod/api-5c47cbc794-q6f68   1/1     Running   0          25s   10.42.0.66   vm     <none>           <none>
pod/api-5c47cbc794-szd82   1/1     Running   0          25s   10.42.0.63   vm     <none>           <none>
pod/cliente                1/1     Running   0          25s   10.42.0.65   vm     <none>           <none>
```

Se ven las tres capas. El Deployment guarda lo que quieres (tres réplicas de esta plantilla de pod). Crea un ReplicaSet por cada versión de la plantilla; el sufijo `5c47cbc794` es un hash de la plantilla. El ReplicaSet es el que mantiene el número de pods, comparando sin parar los que hay con los que debería haber.

El Service da un nombre fijo (`api`, o `api.tienda.svc.cluster.local` desde otro namespace) y una IP virtual que no cambia aunque los pods vayan y vengan:

```bash
kubectl -n tienda get service api
kubectl -n tienda get endpointslices -l kubernetes.io/service-name=api
kubectl -n tienda logs cliente --tail=3
```

```
NAME   TYPE        CLUSTER-IP     EXTERNAL-IP   PORT(S)   AGE
api    ClusterIP   10.43.44.214   <none>        80/TCP    26s
NAME        ADDRESSTYPE   PORTS   ENDPOINTS                          AGE
api-454hs   IPv4          8080    10.42.0.63,10.42.0.64,10.42.0.66   25s
14:49:16 OK 1.0.0 api-5c47cbc794-q6f68
14:49:17 OK 1.0.0 api-5c47cbc794-fvjfn
14:49:17 OK 1.0.0 api-5c47cbc794-q6f68
```

El Service elige pods por etiqueta (`selector`), no por nombre, y la lista real de destinos está en el EndpointSlice. Lo primero que miro siempre cuando "el Service no responde" es esta lista: si sale vacía, o el selector no casa con las etiquetas de los pods, o ningún pod está listo.

Ahora borra un pod, como si se hubiera caído su nodo:

```bash
kubectl -n tienda delete pod api-5c47cbc794-fvjfn    # usa el nombre de uno de los tuyos
kubectl -n tienda get pods -l app.kubernetes.io/name=tienda-api
sleep 15; ./scripts/contar_fallos.sh 20
```

```
NAME                   READY   STATUS              RESTARTS   AGE
api-5c47cbc794-589wn   0/1     ContainerCreating   0          1s
api-5c47cbc794-q6f68   1/1     Running             0          26s
api-5c47cbc794-szd82   1/1     Running             0          26s
últimos 20s: 98 peticiones, 14 fallidas
respuestas correctas por versión:
     84   1.0.0
primer fallo: 14:49:19 FALLO wget: can't connect to remote host (10.43.44.214): Connection refused
último fallo: 14:49:27 FALLO wget: can't connect to remote host (10.43.44.214): Connection refused
tipos de error:
     14 wget: can't connect to remote host (10.43.44.214): Connection refused
```

El ReplicaSet ha creado un pod nuevo en un segundo. Pero fíjate en los fallos: durante ocho segundos, una de cada tres peticiones acaba en `Connection refused`. El pod nuevo entró en el Service en cuanto arrancó su proceso, como en el paso 2, y el Service le mandó su parte del tráfico mientras cargaba la caché.

### 6. Medir el corte de una actualización

Espera unos veinte segundos para que el contador parta limpio y actualiza:

```bash
kubectl -n tienda set image deployment/api api=tienda-api:1.1.0
time kubectl -n tienda rollout status deployment/api
sleep 12; ./scripts/contar_fallos.sh 30
```

```
deployment.apps/api image updated
Waiting for deployment "api" rollout to finish: 1 out of 3 new replicas have been updated...
...
deployment "api" successfully rolled out

real	0m2.827s
...
últimos 30s: 137 peticiones, 35 fallidas
respuestas correctas por versión:
     83   1.0.0
     19   1.1.0
primer fallo: 14:49:55 FALLO wget: can't connect to remote host (10.43.44.214): Connection refused
último fallo: 14:50:04 FALLO wget: can't connect to remote host (10.43.44.214): Connection refused
tipos de error:
     34 wget: can't connect to remote host (10.43.44.214): Connection refused
      1 wget: download timed out
```

El rollout "salió bien" en menos de tres segundos y durante nueve segundos la tienda no funcionó. La estrategia por defecto de un Deployment es `RollingUpdate`: crea pods nuevos y borra viejos poco a poco, y solo borra un viejo cuando un nuevo está disponible. El problema es la definición de disponible. Sin readiness probe, un pod nuevo está disponible en cuanto arranca, así que Kubernetes cambió los tres en cadena y dejó la tienda con tres pods que aún no escuchaban.

Esto es lo que veían los clientes en cada despliegue. Ningún ajuste de `maxSurge` o `maxUnavailable` lo arregla por sí solo, porque el fallo está en que Kubernetes no sabe cuándo está lista la API.

### 7. El Deployment bueno

Abre `k8s/30-deployment.yaml` y léelo entero antes de aplicarlo. Lo nuevo respecto al paso 5:

- **Tres probes.** La `startupProbe` pregunta a `/cgi-bin/vivo` cada 2 segundos y da hasta 30 segundos para arrancar; mientras no pasa, las otras dos ni se ejecutan. La `readinessProbe` pregunta a `/cgi-bin/listo` cada 3 segundos y decide si el pod recibe tráfico. La `livenessProbe` pregunta a `/cgi-bin/vivo` cada 5 segundos y, tras tres fallos seguidos, el kubelet reinicia el contenedor.
- **Estrategia.** `maxSurge: 1` y `maxUnavailable: 0`: durante una actualización puede haber un pod de más, nunca uno de menos. `minReadySeconds: 5` exige que un pod nuevo aguante cinco segundos listo antes de contar como disponible.
- **`progressDeadlineSeconds: 60`.** Si en un minuto el rollout no avanza, se marca como fallido.
- **`preStop` con `sleep 5`.** Cuando se borra un pod, quitarlo de los endpoints y mandarle SIGTERM ocurren a la vez, en componentes distintos. Esos cinco segundos dan margen para que kube-proxy deje de enviarle conexiones antes de que el proceso se pare.
- **Recursos.** `requests` de 50m de CPU y 32Mi de memoria, que es lo que el scheduler reserva, y límite de memoria de 64Mi. No lleva límite de CPU a propósito: al pasarse de CPU el contenedor se frena, y un límite bajo frena la API justo en los picos. Con memoria no hay término medio, si se pasa el kernel lo mata (`OOMKilled`).
- **`securityContext`.** `runAsNonRoot`, usuario 65534, `seccompProfile: RuntimeDefault`, sin escalada de privilegios, sin capacidades y con la raíz en solo lectura. Como la API escribe en `/tmp`, se le monta un `emptyDir`.
- **El Secret como fichero** en `/etc/tienda/secreto`, no como variable de entorno. Las variables se ven en `kubectl describe`, acaban en volcados de error y las heredan todos los procesos hijos.

Antes de aplicar, valida. Un error de tecleo en un YAML de Kubernetes no siempre da error: un campo con el nombre mal escrito se puede ignorar sin avisar, y te quedas sin probe creyendo que la tienes.

```bash
kubeconform -strict -summary -kubernetes-version 1.32.0 k8s/ heredado/
sed 's/readinessProbe:/readinesProbe:/' k8s/30-deployment.yaml > /tmp/errata.yaml
kubeconform -strict /tmp/errata.yaml
kubectl apply --dry-run=server -f k8s/30-deployment.yaml
```

```
Summary: 7 resources found in 7 files - Valid: 7, Invalid: 0, Errors: 0, Skipped: 0
/tmp/errata.yaml - Deployment api is invalid: problem validating schema. Check JSON formatting: jsonschema: '/spec/template/spec/containers/0' does not validate with https://raw.githubusercontent.com/yannh/kubernetes-json-schema/master/master-standalone-strict/deployment-apps-v1.json#/properties/spec/properties/template/properties/spec/properties/containers/items/additionalProperties: additionalProperties 'readinesProbe' not allowed
deployment.apps/api configured (server dry run)
```

kubeconform compara con el esquema de la API sin tocar el clúster (en un pipeline es lo primero que pondría), y con `-strict` detecta campos que no existen. `--dry-run=server` va un paso más allá: el API server hace todas las validaciones y pasa las admisiones, Pod Security incluida, pero no guarda nada.

Ahora sí:

```bash
kubectl apply -f k8s/30-deployment.yaml
sleep 6; kubectl -n tienda get pods -l app.kubernetes.io/name=tienda-api
kubectl -n tienda rollout status deployment/api
```

```
deployment.apps/api configured
NAME                   READY   STATUS    RESTARTS   AGE
api-56df78b845-flrzq   1/1     Running   0          20s
api-56df78b845-h2555   1/1     Running   0          22s
api-56df78b845-x9t86   1/1     Running   0          21s
api-7ddf4f46bf-9grm9   0/1     Running   0          6s
...
deployment "api" successfully rolled out
```

Por fin un pod `Running` que dice `0/1`: está arrancado, pero no listo, y mientras tanto no recibe tráfico. Los tres viejos siguen atendiendo. Comprueba lo demás:

```bash
kubectl -n tienda exec deploy/api -- id
kubectl -n tienda exec deploy/api -- touch /prueba
kubectl -n tienda exec deploy/api -- ls -l /etc/tienda/secreto/
kubectl -n tienda get pods -l app.kubernetes.io/name=tienda-api -o custom-columns=POD:.metadata.name,QOS:.status.qosClass
```

```
uid=65534(nobody) gid=65534(nobody) groups=65534(nobody)
touch: /prueba: Read-only file system
command terminated with exit code 1
total 0
lrwxrwxrwx    1 root     root            16 Jan  1 14:50 API_TOKEN -> ..data/API_TOKEN
POD                    QOS
api-56df78b845-h2555   BestEffort
api-7ddf4f46bf-9grm9   Burstable
api-7ddf4f46bf-wtz85   Burstable
api-7ddf4f46bf-xj4l8   Burstable
```

El fichero del Secret es un enlace a `..data/`: así el kubelet puede cambiar el contenido de golpe si se actualiza el Secret, y la aplicación lo ve sin reiniciar (al revés que las variables de entorno, como verás en el paso 11). Los pods nuevos son `Burstable` porque tienen `requests` pero no límites iguales en todo; `Guaranteed` exigiría `limits` idénticos a `requests` en CPU y memoria. El `BestEffort` que queda es un pod viejo terminando.

### 8. La misma actualización, con probes

```bash
kubectl -n tienda set image deployment/api api=tienda-api:1.1.0
kubectl -n tienda annotate deployment/api kubernetes.io/change-cause="1.1.0: listado de pedidos más rápido"
time kubectl -n tienda rollout status deployment/api
./scripts/contar_fallos.sh 75
kubectl -n tienda rollout history deployment/api
```

```
deployment.apps/api image updated
deployment.apps/api annotated
...
deployment "api" successfully rolled out

real	0m44.984s
...
últimos 75s: 367 peticiones, 0 fallidas
respuestas correctas por versión:
    244   1.0.0
    123   1.1.0
deployment.apps/api 
REVISION  CHANGE-CAUSE
1         <none>
2         <none>
3         <none>
4         1.1.0: listado de pedidos más rápido
```

45 segundos en vez de 3, y ninguna petición perdida. El rollout va pod a pod: crea uno nuevo (el `maxSurge`), espera a que pase la readiness y aguante `minReadySeconds`, y solo entonces borra un viejo, que antes de pararse espera los cinco segundos del `preStop`. El cambio del paso 7, del Deployment sin probes al bueno, tampoco perdió ninguna. Si lanzas `contar_fallos.sh 60` justo después del paso 7 puede que veas los últimos fallos del paso 6; mira la hora, son anteriores al `apply`.

La anotación `kubernetes.io/change-cause` es lo que aparece en el historial. Las revisiones 1 a 3 no la tienen y por eso salen como `<none>`: son el Deployment sin probes en 1.0.0, el mismo en 1.1.0 y el bueno en 1.0.0. Antes se usaba `--record`, que está obsoleto; en un pipeline la anotación la pone el propio pipeline con el número de versión o el commit.

### 9. La versión rota

```bash
kubectl -n tienda set image deployment/api api=tienda-api:1.2.0
kubectl -n tienda annotate deployment/api kubernetes.io/change-cause="1.2.0: nueva conexión a la base de datos" --overwrite
time kubectl -n tienda rollout status deployment/api
```

```
Waiting for deployment "api" rollout to finish: 1 out of 3 new replicas have been updated...
error: deployment "api" exceeded its progress deadline

real	1m0.089s
```

`rollout status` se queda esperando y, al pasar los 60 segundos de `progressDeadlineSeconds`, sale con error (y con código distinto de cero, que es lo que un pipeline necesita para pararse). Qué ha pasado:

```bash
kubectl -n tienda get replicaset,pods -l app.kubernetes.io/name=tienda-api
kubectl -n tienda get deployment api -o jsonpath='{range .status.conditions[*]}{.type}{"\t"}{.status}{"\t"}{.reason}{"\n"}{end}'
```

```
NAME                             DESIRED   CURRENT   READY   AGE
replicaset.apps/api-56df78b845   0         0         0       3m12s
replicaset.apps/api-5c47cbc794   0         0         0       4m14s
replicaset.apps/api-7ddf4f46bf   0         0         0       2m56s
replicaset.apps/api-858556bdc5   1         1         0       61s
replicaset.apps/api-cd566d56b    3         3         3       113s

NAME                       READY   STATUS    RESTARTS   AGE
pod/api-858556bdc5-gw8x9   0/1     Running   0          61s
pod/api-cd566d56b-2z9xl    1/1     Running   0          96s
pod/api-cd566d56b-bxl4w    1/1     Running   0          113s
pod/api-cd566d56b-ssn5h    1/1     Running   0          78s
Available	True	MinimumReplicasAvailable
Progressing	False	ProgressDeadlineExceeded
```

Un pod de la 1.2.0 que nunca llega a listo, y los tres de la 1.1.0 intactos. Con `maxUnavailable: 0`, Kubernetes no puede quitar un viejo hasta que un nuevo esté disponible, y eso no va a pasar. Los ReplicaSets con 0 réplicas son las versiones anteriores que se guardan para volver atrás (`revisionHistoryLimit: 5`).

Para saber por qué no está listo, los eventos del pod y sus logs:

```bash
kubectl -n tienda describe pod api-858556bdc5-gw8x9 | sed -n '/^Events/,$p'
kubectl -n tienda logs api-858556bdc5-gw8x9 --tail=3
```

```
Events:
  Type     Reason     Age                From               Message
  ----     ------     ----               ----               -------
  Normal   Scheduled  60s                default-scheduler  Successfully assigned tienda/api-858556bdc5-gw8x9 to vm
  Normal   Pulled     60s                kubelet            Container image "tienda-api:1.2.0" already present on machine
  Normal   Created    60s                kubelet            Created container: api
  Normal   Started    60s                kubelet            Started container api
  Warning  Unhealthy  50s (x5 over 58s)  kubelet            Startup probe failed: Get "http://10.42.0.77:8080/cgi-bin/vivo": dial tcp 10.42.0.77:8080: connect: connection refused
  Warning  Unhealthy  0s (x17 over 48s)  kubelet            Readiness probe failed: HTTP probe failed with statuscode: 503
tienda-api 1.2.0: /listo -> 503, falta DB_URL
tienda-api 1.2.0: /listo -> 503, falta DB_URL
tienda-api 1.2.0: /listo -> 503, falta DB_URL
```

Los cinco fallos de la startup probe son los diez segundos de carga de caché, normales. Lo que no se arregla es la readiness: la 1.2.0 espera la variable `DB_URL` y el ConfigMap sigue teniendo `DB_HOST`. Es el fallo más típico al cambiar de versión: el código cambió su "contrato" de configuración y nadie tocó la configuración.

Mientras tanto, la tienda:

```bash
./scripts/contar_fallos.sh 70
```

```
últimos 70s: 342 peticiones, 0 fallidas
respuestas correctas por versión:
     11   1.0.0
    331   1.1.0
```

Cero fallos. Ni una petición llegó a la 1.2.0, porque un pod que no está listo no entra en el Service. Queda volver atrás:

```bash
kubectl -n tienda rollout undo deployment/api
kubectl -n tienda rollout status deployment/api
kubectl -n tienda rollout history deployment/api
```

```
deployment.apps/api rolled back
deployment "api" successfully rolled out
deployment.apps/api 
REVISION  CHANGE-CAUSE
1         <none>
2         <none>
3         <none>
5         1.2.0: nueva conexión a la base de datos
6         1.1.0: listado de pedidos más rápido
```

`rollout undo` vuelve a la revisión anterior, la 4, y la convierte en la 6: el ReplicaSet `api-cd566d56b` sube de número de revisión y el de la 1.2.0 baja a cero. Es instantáneo porque los pods de la 1.1.0 nunca se fueron. Para ir a una concreta, `--to-revision=N`, y antes de hacerlo puedes ver qué tenía con `kubectl rollout history deployment/api --revision=N`.

### 10. Readiness frente a liveness

Cuelga uno de los pods a propósito y mira qué hace cada probe:

```bash
kubectl -n tienda exec api-cd566d56b-2z9xl -- wget -qO- http://127.0.0.1:8080/cgi-bin/bloquear
for i in 1 2 3 4 5 6; do
  sleep 5; echo "--- +$((i*5))s"
  kubectl -n tienda get pod api-cd566d56b-2z9xl --no-headers
  kubectl -n tienda get endpointslices -l kubernetes.io/service-name=api \
    -o jsonpath='{range .items[*].endpoints[*]}{.targetRef.name}={.conditions.ready} {end}{"\n"}'
done
```

```
bloqueado: api-cd566d56b-2z9xl
--- +5s
api-cd566d56b-2z9xl   1/1   Running   0     117s
api-cd566d56b-bxl4w=true api-cd566d56b-2z9xl=true api-cd566d56b-ssn5h=true 
--- +10s
api-cd566d56b-2z9xl   0/1   Running   0     2m2s
api-cd566d56b-bxl4w=true api-cd566d56b-2z9xl=false api-cd566d56b-ssn5h=true 
--- +15s
api-cd566d56b-2z9xl   0/1   Running   0     2m7s
api-cd566d56b-bxl4w=true api-cd566d56b-2z9xl=false api-cd566d56b-ssn5h=true 
--- +20s
api-cd566d56b-2z9xl   0/1   Running   1 (0s ago)   2m12s
api-cd566d56b-bxl4w=true api-cd566d56b-2z9xl=false api-cd566d56b-ssn5h=true 
--- +25s
api-cd566d56b-2z9xl   0/1   Running   1 (5s ago)   2m17s
...
```

Primero actúa la readiness: a los diez segundos el pod pasa a `0/1` y su endpoint a `ready=false`, así que deja de recibir tráfico. El pod sigue ahí. A los veinte segundos la liveness ha fallado tres veces y el kubelet reinicia el contenedor (`RESTARTS 1`). Los eventos lo cuentan en orden:

```
  Warning  Unhealthy  16s (x3 over 26s)    kubelet            Liveness probe failed: Get "http://10.42.0.75:8080/cgi-bin/vivo": context deadline exceeded (Client.Timeout exceeded while awaiting headers)
  Normal   Killing    16s                  kubelet            Container api failed liveness probe, will be restarted
  Warning  Unhealthy  12s (x7 over 27s)    kubelet            Readiness probe failed: Get "http://10.42.0.75:8080/cgi-bin/listo": context deadline exceeded (Client.Timeout exceeded while awaiting headers)
```

Tras el reinicio el contenedor vuelve a pasar la startup probe y a entrar en el Service. El `/tmp` es un `emptyDir`, que sobrevive a los reinicios del contenedor (solo se borra con el pod), y por eso `arrancar.sh` borra la marca de bloqueo al empezar. El coste:

```bash
./scripts/contar_fallos.sh 40
```

```
últimos 40s: 166 peticiones, 3 fallidas
...
      3 wget: download timed out
```

Tres peticiones fueron al pod colgado antes de que la readiness lo sacara. Bajar `periodSeconds` y `failureThreshold` reduce esa ventana a costa de más peticiones de comprobación y de sacar pods por un pico puntual; es un equilibrio, no hay número mágico.

### 11. Cambiar la configuración

```bash
kubectl -n tienda patch configmap api-config --type merge -p '{"data":{"NOMBRE_TIENDA":"tienda-rebajas"}}'
sleep 5; kubectl -n tienda exec deploy/api -- wget -qO- http://127.0.0.1:8080/cgi-bin/pedidos
```

```
configmap/api-config patched
{"version":"1.1.0","pod":"api-cd566d56b-bxl4w","tienda":"tienda-demo","pedidos_pendientes":12}
```

Sigue diciendo `tienda-demo`. Las variables de entorno se leen al crear el contenedor y no se vuelven a mirar. Hay que recrear los pods, y la forma limpia es otro rollout:

```bash
kubectl -n tienda rollout restart deployment/api
kubectl -n tienda rollout status deployment/api
kubectl -n tienda exec deploy/api -- wget -qO- http://127.0.0.1:8080/cgi-bin/pedidos
kubectl -n tienda get deployment api -o jsonpath='{.spec.template.metadata.annotations}'; echo
```

```
deployment.apps/api restarted
...
deployment "api" successfully rolled out
{"version":"1.1.0","pod":"api-6675db766-h8mxs","tienda":"tienda-rebajas","pedidos_pendientes":12}
{"kubectl.kubernetes.io/restartedAt":"2027-01-01T15:54:12+01:00"}
```

`rollout restart` no tiene magia: escribe una anotación con la hora en la plantilla del pod, la plantilla cambia y eso dispara una actualización normal, con sus probes y su `maxUnavailable: 0`. Herramientas como Kustomize (`configMapGenerator`) o Helm (una anotación con el hash del ConfigMap) hacen lo mismo automáticamente cada vez que cambia la configuración.

### 12. Comprobar el resultado

```bash
./scripts/comprobar.sh
```

```
OK   namespace con Pod Security restricted
OK   3 de 3 réplicas disponibles
OK   imagen con versión fija: tienda-api:1.1.0
OK   tiene startupProbe
OK   tiene readinessProbe
OK   tiene livenessProbe
OK   requests (50m, 32Mi) y límite de memoria (64Mi)
OK   raíz en solo lectura y sin escalada de privilegios
OK   maxUnavailable=0: nunca baja de 3 pods durante un rollout
OK   el Service api tiene 3 endpoints listos
OK   respuesta por el Service: {"version":"1.1.0","pod":"api-6675db766-h8mxs","tienda":"tienda-rebajas","pedidos_pendientes":12}
OK   6 ReplicaSets guardados: hay a qué volver con rollout undo

todo correcto
```

El script sale con código 1 si algo falla, así que se puede poner detrás de un despliegue en un pipeline. Y el balance de los últimos cinco minutos, con dos actualizaciones, una versión rota, un rollback, un pod colgado y un reinicio de configuración:

```
últimos 300s: 1437 peticiones, 3 fallidas
```

## Retos

1. Arregla la 1.2.0 de verdad: añade `DB_URL` al ConfigMap (puede convivir con `DB_HOST`), despliega la 1.2.0 y comprueba con `contar_fallos.sh` que no se pierde nada. ¿En qué orden hay que hacer los dos cambios y por qué?
2. Vuelve a poner el Deployment bueno con `preStop` quitado y repite la actualización del paso 8 varias veces. ¿Aparecen fallos? ¿De qué tipo?
3. Cambia la liveness para que mire `/cgi-bin/listo` y despliega la 1.2.0. ¿Qué pasa con el pod nuevo? Relaciónalo con la pregunta 4.
4. Quita la `startupProbe`, deja la liveness con `periodSeconds: 2` y `failureThreshold: 2`, y sube `ARRANQUE_SEG` a 20 en el ConfigMap. ¿Qué estado ves en los pods nuevos y por qué no llegan nunca a arrancar?
5. Añade un `PodDisruptionBudget` con `minAvailable: 2` y prueba `kubectl drain` sobre el nodo (con kind, crea antes un clúster de dos nodos trabajadores).
6. Pasa `k8s/` a Kustomize con un `configMapGenerator` y comprueba que cambiar un valor del ConfigMap provoca un rollout sin `rollout restart`.

## Problemas típicos

| Síntoma | Causa probable | Qué mirar |
|---|---|---|
| Pod en `ErrImagePull` o `ImagePullBackOff` | La imagen no está en el nodo e intenta descargarla | Vuelve a lanzar `construir_imagenes.sh` con el destino correcto; `imagePullPolicy` debe ser `IfNotPresent` |
| `Error from server (Forbidden) ... violates PodSecurity` | Falta algo del `securityContext` | El mensaje lista cada campo; compáralo con `k8s/30-deployment.yaml` |
| Pods `Running` pero `0/1` para siempre | Falla la readiness | `kubectl describe pod` (eventos) y `kubectl logs` |
| `CreateContainerConfigError` | El ConfigMap o el Secret no existen | `kubectl -n tienda get cm,secret`; el Secret se crea a mano en el paso 4 |
| El Service no responde | EndpointSlice vacío | Etiquetas de los pods frente al `selector` del Service, y que haya pods listos |
| Un pod tarda 20-30 s en borrarse | El proceso no atiende SIGTERM, o el `preStop` es largo | `terminationGracePeriodSeconds`, y el PID 1 de la imagen |
| `kind load` dice que la imagen no existe | El clúster kind no se llama `tienda` | `kind get clusters`; el script usa `--name tienda` |
| `contar_fallos.sh` sale vacío | El pod cliente no está corriendo | `kubectl -n tienda get pod cliente` |

## Limpiar

```bash
./scripts/limpiar.sh             # borra los namespaces tienda y heredado
./scripts/limpiar.sh --cluster   # además borra el clúster kind
docker rmi tienda-api:1.0.0 tienda-api:1.1.0 tienda-api:1.2.0
```

Borrar un namespace borra todo lo que contiene, Secret incluido. Si usaste k3s o minikube, las imágenes cargadas en el nodo se quedan hasta que borres el clúster o las quites con `k3s ctr images rm` o `minikube image rm`.
