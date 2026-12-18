# Un Dockerfile que se puede llevar a producción

Una imagen de más de 1 GB, que corre como root, que lleva un token dentro y que tarda diez segundos en pararse. El Dockerfile tiene siete líneas y funciona, así que nadie lo había mirado. En este lab se diagnostica cada problema con comandos, se reescribe el Dockerfile y se acaba con una imagen de 9 MB que pasa una lista de comprobaciones automática.

Nivel: básico-intermedio. Hace falta haber usado `docker run` y `docker build` alguna vez. No hace falta saber Go: el programa viene hecho y lo que importa es cómo se empaqueta.

## El escenario

La tienda online del [lab de Git](../git-equipo-ramas-conflictos/README.md) (ficticia) tiene una API pequeña que dice cuántas unidades quedan de cada producto. La desplegó un proveedor con `Dockerfile.original` y hay varias quejas:

- cada despliegue tarda mucho en descargar la imagen en el servidor;
- al actualizar, la API se queda colgada unos segundos y se cortan peticiones;
- el proveedor de stock ha avisado de que alguien usa su token desde una IP que no es de la tienda.

La imagen está en un registro al que tienen acceso varias personas externas. Preguntas (respuestas en [SOLUCION.md](SOLUCION.md)):

1. El Dockerfile hace `rm -f .env`. ¿Cómo ha podido salir el token de la imagen?
2. ¿Por qué `docker stop` tarda diez segundos y acaba con código 137?
3. ¿Qué aporta que la imagen final no tenga shell? ¿Y qué complica?
4. ¿Por qué `go.mod` se copia antes que el código, si al final se copia todo?
5. ¿Qué hay que hacer con el token, además de arreglar el Dockerfile?

## Requisitos

- Docker Engine 23 o posterior (usa BuildKit por defecto) o Docker Desktop. Comprueba con `docker version` que responde también la parte `Server`.
- Unos 2 GB libres para la imagen base de Go y conexión la primera vez.
- Opcional: [hadolint](https://github.com/hadolint/hadolint) para revisar Dockerfiles. También vale `pip install hadolint-bin`.

Sobre las salidas de este README: son reales, pero se obtuvieron en un entorno sin acceso a Docker Hub, con una imagen base equivalente montada a mano (Go 1.26, gcc y git sobre Ubuntu) y etiquetada como `golang:1.26-bookworm`. Con la oficial, el tamaño de la imagen original y los tiempos te saldrán distintos, aunque del mismo orden. La imagen final no depende de eso, porque solo lleva el binario.

## Qué hay en la carpeta

| Fichero | Para qué |
|---|---|
| `app/` | La API en Go, con sus tests, y los dos Dockerfiles. |
| `app/Dockerfile.original` | El que hay en producción. |
| `app/Dockerfile` | El corregido. Intenta escribir el tuyo antes de abrirlo. |
| `app/.dockerignore` | Qué puede entrar en el build. `Dockerfile.original.dockerignore` está vacío para reproducir que antes no había. |
| `scripts/buscar_en_capas.sh` | Busca un texto en todas las capas de una imagen. |
| `scripts/comprobar.sh` | Lista de comprobaciones de una imagen; sale con error si falla alguna. |
| `scripts/limpiar.sh` | Borra lo que crea el lab. |
| `ejemplo-workflow/ci.yml` | Las mismas comprobaciones en GitHub Actions. |

## Pasos

Desde la carpeta del lab.

### 1. Construir la imagen tal y como está

```bash
cat app/Dockerfile.original
cp app/.env.ejemplo app/.env
docker build -f app/Dockerfile.original -t existencias:original app
docker image ls existencias
```

```
IMAGE                  ID             DISK USAGE   CONTENT SIZE   EXTRA
existencias:original   7166f5439294       1.08GB          256MB
```

El último argumento de `docker build`, `app`, es el contexto: la carpeta cuyo contenido se manda al motor de Docker y de donde pueden copiar los `COPY`. `-f` dice qué Dockerfile usar y `-t` pone nombre y etiqueta.

El `.env` lo crea cada uno en su máquina a partir del ejemplo. Está en `.gitignore`, así que en el repositorio no se ve, pero en el contexto sí está.

Las dos columnas de tamaño son de Docker 29: lo que ocupa en disco descomprimida y lo que se descarga comprimida. Versiones anteriores enseñan una sola columna, `SIZE`, que se parece a la primera.

### 2. Ver de qué está hecha

```bash
docker history --format '{{.Size}}\t{{.CreatedBy}}' existencias:original
```

```
0B	CMD ["sh" "arrancar.sh"]
0B	EXPOSE 8080/tcp
105MB	RUN /bin/sh -c go build -o api . # buildkit
8.19kB	RUN /bin/sh -c rm -f .env # buildkit
57.3kB	COPY . . # buildkit
8.19kB	WORKDIR /app
721MB
```

Se lee de abajo arriba. Cada instrucción que toca ficheros crea una capa, y una imagen es la suma de todas. Los 721 MB del fondo son la base: un sistema con el compilador de Go, gcc, git y compañía. Con la imagen oficial verás ahí varias líneas. Los 105 MB de la compilación son el binario más la caché de Go, que se queda dentro sin que nadie la quiera.

Fíjate en la línea del `rm -f .env`. No resta: suma otra capa.

### 3. Arrancarla y mirar dentro

```bash
docker run -d --name api-original -p 127.0.0.1:8080:8080 existencias:original
curl -s 'http://127.0.0.1:8080/existencias?sku=CAM-001'
docker exec api-original id
docker exec api-original ls -a /app
```

```
{"sku":"CAM-001","unidades":42}
uid=0(root) gid=0(root) groups=0(root)
.
..
.dockerignore
.env.ejemplo
.gitignore
Dockerfile
Dockerfile.original
Dockerfile.original.dockerignore
api
arrancar.sh
existencias.json
go.mod
main.go
main_test.go
```

`-p 127.0.0.1:8080:8080` publica el puerto solo en tu máquina. Si escribes `-p 8080:8080` lo publica en todas las interfaces, y Docker mete sus reglas de iptables por delante de UFW, así que un servidor con el cortafuegos "cerrado" queda abierto. Merece la pena acostumbrarse a poner la IP.

Dos problemas a la vista. El proceso es root: root dentro del contenedor es el mismo uid 0 que fuera, con menos capacidades, y cualquier fallo de aislamiento o volumen mal montado sale mucho más caro. Y hay código fuente, tests y Dockerfiles en un sitio donde solo hace falta un binario. El `.env` no aparece, que es lo que hizo pensar a todos que estaba bien.

### 4. Sacar el token de una imagen que "no lo tiene"

```bash
./scripts/buscar_en_capas.sh existencias:original PROVEEDOR_TOKEN=
```

```
capa d821e15632ea: /app/.env
capa d821e15632ea: /app/.env.ejemplo
capas revisadas: 5
el texto esta dentro de la imagen
```

`docker save` exporta la imagen como un tar que dentro lleva un tar por capa. El script los abre uno a uno y hace un `grep`. El `.env` está entero en la capa del `COPY . .`. El `rm` posterior solo añadió una marca de borrado en la capa siguiente, que hace que el contenedor no lo enseñe. Cualquiera que pueda descargar la imagen puede hacer lo mismo en un minuto, sin ejecutarla.

(`.env.ejemplo` sale porque contiene la misma variable. No es secreto, pero tampoco pinta nada en la imagen.)

Los registros y las herramientas de escaneo automatizan esta búsqueda, y quien busca credenciales en imágenes públicas, también.

### 5. Pararla con un cronómetro

```bash
time docker stop api-original
docker logs api-original
docker inspect -f '{{.State.ExitCode}}' api-original
docker rm api-original
```

```
real	0m10.071s

arrancando la api
2026/12/18 14:38:55 aviso: sin PROVEEDOR_TOKEN, no se consultará al proveedor
2026/12/18 14:38:55 version dev escuchando en :8080 (uid 0)
137
```

`docker stop` manda SIGTERM al proceso 1 del contenedor, espera diez segundos y, si sigue vivo, manda SIGKILL. 137 es 128 + 9, o sea, murió por la señal 9. La API sabe cerrar ordenadamente (mira el final de `main.go`), pero en el log no hay ni rastro de que lo haya intentado.

La razón se ve si miras los procesos con el contenedor en marcha (`docker top api-original` también sirve):

```
1 sh arrancar.sh
7 ./api
```

El proceso 1 es la shell que ejecuta `arrancar.sh`, y la API es hija suya. La shell no reenvía la señal. Además el núcleo trata al PID 1 de forma especial: ignora las señales para las que no ha definido qué hacer, y por eso tampoco muere `sh`. En cada despliegue se pierden diez segundos y se cortan a la fuerza las peticiones en curso.

Si un script de arranque hace falta de verdad, la última línea tiene que ser `exec ./api`, que sustituye la shell por el programa.

### 6. Ver cómo se rompe la caché

Añade un comentario a `main.go` y vuelve a construir:

```bash
echo "// un comentario" >> app/main.go
docker build --progress=plain -f app/Dockerfile.original -t existencias:original app 2>&1 |
    grep -E 'CACHED|DONE|^#[0-9]+ \['
sed -i '$d' app/main.go
```

```
#5 [2/5] WORKDIR /app
#5 CACHED
#6 [3/5] COPY . .
#6 DONE 0.0s
#7 [4/5] RUN rm -f .env
#7 DONE 0.1s
#8 [5/5] RUN go build -o api .
#8 DONE 16.4s
```

Docker reutiliza una capa si la instrucción y los ficheros que copia son los mismos. En cuanto una cambia, esa y todas las siguientes se rehacen. Con `COPY . .` al principio, tocar cualquier fichero de la carpeta, aunque sea el README, obliga a repetir todo. En un proyecto con dependencias eso incluye volver a descargarlas. `--progress=plain` saca el registro completo en vez de la pantalla que se va reescribiendo.

### 7. El `.dockerignore`, al revés de como se suele hacer

```
*
!go.mod
!go.sum
!*.go
!existencias.json
```

Se ignora todo y se deja pasar una lista. Lo habitual es lo contrario, ir apuntando `.env`, `.git`, `node_modules`..., y siempre falta algo: el `.env.produccion` que alguien creó ayer, una clave, un volcado de la base de datos. Con la lista de permitidos, lo que se te olvide no entra y el build falla a la vista.

El `.dockerignore` actúa antes que nada: lo ignorado no llega al motor de Docker, así que no hay instrucción que pueda copiarlo.

### 8. Escribir el Dockerfile en dos etapas

Abre `app/Dockerfile`. Lo esencial:

```dockerfile
FROM golang:1.26-bookworm AS build
WORKDIR /src
COPY go.mod ./
RUN go mod download
COPY *.go existencias.json ./
RUN go vet ./... && go test ./...
ARG VERSION=dev
RUN CGO_ENABLED=0 go build -trimpath \
    -ldflags="-s -w -X main.version=${VERSION}" -o /salida/api .

FROM scratch
COPY --from=build /salida/api /api
USER 65532:65532
EXPOSE 8080
HEALTHCHECK --interval=10s --timeout=3s --start-period=2s CMD ["/api", "-salud"]
ENTRYPOINT ["/api"]
```

Cada `FROM` empieza una imagen nueva. La primera etapa tiene el compilador y se tira; de ella solo pasa lo que se nombra en `COPY --from=build`. Lo demás, capas incluidas, no forma parte del resultado.

`scratch` es una imagen vacía: ni shell, ni libc, ni certificados. Se puede usar porque `CGO_ENABLED=0` hace que Go genere un binario que no necesita ninguna biblioteca del sistema. Ojo: si el programa hiciera llamadas HTTPS hacia fuera, habría que copiar también los certificados raíz (`COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/`). Para Python, Node o Java no sirve `scratch`, pero la idea es la misma con una base `-slim` o distroless.

`USER` va con números porque en `scratch` no existe `/etc/passwd`. También le viene bien a Kubernetes: con `runAsNonRoot: true` necesita un uid numérico para comprobar que no es root. 65532 es el que usan las imágenes distroless, por convención.

El `HEALTHCHECK` llama al propio binario con `-salud`, que pide `/salud` y sale con 0 o 1. Es el apaño habitual cuando no hay `curl`. Kubernetes no hace caso a esta instrucción, allí se definen probes en el manifiesto.

`ENTRYPOINT` va con corchetes (forma exec), sin shell de por medio, para que la API sea el PID 1.

### 9. Construir, comparar y probar

```bash
docker build --build-arg VERSION=1.0.0 -t existencias:1.0.0 app
docker image ls existencias
docker run -d --name api -p 127.0.0.1:8080:8080 existencias:1.0.0
sleep 12
curl -s http://127.0.0.1:8080/salud
docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}'
docker exec api sh
```

```
IMAGE                  ID             DISK USAGE   CONTENT SIZE   EXTRA
existencias:1.0.0      07d18e5fa1b9       9.45MB         2.83MB
existencias:original   53590ac8b66c       1.08GB          256MB
{"estado":"ok","version":"1.0.0"}
NAMES     IMAGE               STATUS
api       existencias:1.0.0   Up 12 seconds (healthy)
OCI runtime exec failed: exec failed: unable to start container process: exec: "sh": executable file not found in $PATH
```

De 256 MB de descarga a menos de 3. El `(healthy)` tarda unos segundos en aparecer: antes pone `health: starting`. El error del final es lo que se busca: si alguien encuentra un fallo en la API, no tiene una shell ni `curl` con los que seguir. La parte incómoda es que tú tampoco; para eso está `docker debug` o, en Kubernetes, `kubectl debug`, que enganchan un contenedor con herramientas al que está corriendo.

Y la parada:

```bash
time docker stop api
docker logs api
docker rm api
```

```
real	0m0.054s

2026/12/18 14:40:22 aviso: sin PROVEEDOR_TOKEN, no se consultará al proveedor
2026/12/18 14:40:22 version 1.0.0 escuchando en :8080 (uid 65532)
2026/12/18 14:40:34 señal recibida, cerrando
2026/12/18 14:40:34 cerrado limpio
```

El token se pasa ahora al arrancar, no al construir: `docker run --env-file app/.env ...`. Con eso deja de estar en la imagen, aunque quien tenga acceso al Docker del servidor lo sigue viendo con `docker inspect`. El siguiente escalón es montarlo como fichero (secrets de compose, de Kubernetes o un gestor de secretos).

### 10. La caché, ahora a favor

Cambia solo la versión:

```bash
docker build --progress=plain --build-arg VERSION=1.0.1 -t existencias:1.0.1 app 2>&1 |
    grep -A1 -E '^#[0-9]+ \[(build|stage)'
```

```
#8 [build 4/7] RUN go mod download
#8 CACHED
#9 [build 5/7] COPY *.go existencias.json ./
#9 CACHED
#10 [build 6/7] RUN go vet ./... && go test ./...
#10 CACHED
#11 [build 7/7] RUN CGO_ENABLED=0 go build -trimpath     -ldflags="-s -w -X main.version=1.0.1" -o /salida/api .
#11 DONE 15.3s
#12 [stage-1 1/1] COPY --from=build /salida/api /api
#12 DONE 0.0s
```

(Recortada.) Solo se repite la compilación, porque `ARG VERSION` está justo antes. Si lo subes a la primera línea de la etapa, cada versión repetiría también los tests. La regla general es ordenar de lo que menos cambia a lo que más.

Prueba también a romper un test. Cambia en `main.go` `"unidades": n` por `"unidades": n + 1` y construye:

```
#10 21.38 --- FAIL: TestRutas (0.00s)
#10 21.38     main_test.go:26: /existencias?sku=CAM-001: 200 {"sku":"CAM-001","unidades":43}
#10 21.38     main_test.go:26: /existencias?sku=CAM-002: 200 {"sku":"CAM-002","unidades":1}
...
ERROR: failed to build: failed to solve: process "/bin/sh -c go vet ./... && go test ./..." did not complete successfully: exit code: 1
```

Con los tests dentro del build no puede existir una imagen que no los pase. Deshaz el cambio antes de seguir.

### 11. Convertirlo en una comprobación automática

```bash
./scripts/comprobar.sh existencias:original
./scripts/comprobar.sh existencias:1.0.0
```

```
MAL  tamaño exportado: 256 MB (maximo 50)
MAL  corre como root
MAL  no tiene HEALTHCHECK
MAL  secreto dentro de la imagen: capa 0d6253661575: /app/.env
OK   arranca en solo lectura y sin capacidades
MAL  no se para limpio (codigo 137, 10 s)

fallos: 5
OK   tamaño exportado: 2 MB (maximo 50)
OK   usuario sin privilegios: 65532:65532
OK   tiene HEALTHCHECK
OK   sin el .env en ninguna capa
OK   arranca en solo lectura y sin capacidades
OK   se para limpio (codigo 0, 0 s)

fallos: 0
```

El script arranca la imagen con `--read-only` (sistema de ficheros en solo lectura), `--cap-drop ALL` (sin ninguna capacidad del núcleo) y `--security-opt no-new-privileges` (un binario setuid no puede subir privilegios). Son tres opciones que casi cualquier API aguanta y casi nadie pone. Si la tuya necesita escribir, dale un `--tmpfs /tmp` en vez de quitar el `--read-only`.

Como sale con código 1 cuando algo falla, encaja tal cual en un pipeline. `ejemplo-workflow/ci.yml` lo hace con GitHub Actions: hadolint, build y comprobación.

Y hablando de hadolint, pásalo por los dos ficheros:

```bash
hadolint app/Dockerfile.original
hadolint app/Dockerfile
```

```
app/Dockerfile.original:7 DL3059 info: Multiple consecutive `RUN` instructions. Consider consolidation.
```

Del original solo le molesta que haya dos `RUN` seguidos. Ni el root, ni el secreto, ni el script de arranque. Un linter ayuda, pero lo importante de este lab lo ha encontrado mirar la imagen, no el Dockerfile.

## Retos

1. Escribe un Dockerfile equivalente para una aplicación de Python: etapa de construcción que instale en un virtualenv, etapa final con `python:3.x-slim`, usuario propio y sin compiladores. Pásale `comprobar.sh`, cambiando el máximo de tamaño.
2. A veces el build necesita un secreto (un registro privado de paquetes). Busca `RUN --mount=type=secret` y demuestra con `buscar_en_capas.sh` que no queda en ninguna capa. Compáralo con pasarlo por `ARG`, que sí se ve en `docker history`.
3. Arregla el original tocando una sola línea de `arrancar.sh` para que pare bien, sin cambiar nada más.
4. Fija la imagen base por digest (`golang:1.26-bookworm@sha256:...`). ¿Qué ganas y quién se encarga de actualizarlo?
5. Escanea las dos imágenes con Trivy o Docker Scout y compara cuántas vulnerabilidades salen del sistema base en cada una.

## Problemas típicos

| Síntoma | Causa probable |
|---|---|
| `Cannot connect to the Docker daemon` | El servicio no está arrancado o tu usuario no está en el grupo `docker`. Ojo: estar en ese grupo equivale a ser root en la máquina. |
| `COPY` falla con `"/fichero": not found` y el fichero existe | Lo está descartando `.dockerignore`. Añádele una línea con `!`. |
| `exec /api: no such file or directory` en `scratch`, con el binario en su sitio | Está enlazado dinámicamente y no encuentra la libc. Falta `CGO_ENABLED=0`. |
| `x509: certificate signed by unknown authority` desde `scratch` | No has copiado los certificados raíz. |
| `port is already allocated` | Otro contenedor u otro programa usa el 8080. Cambia el primero de los dos puertos en `-p`. |
| El contenedor se queda en `unhealthy` | Mira qué dijo la prueba: `docker inspect -f '{{json .State.Health}}' api`. |

## Limpiar

```bash
./scripts/limpiar.sh
docker image rm golang:1.26-bookworm   # si no la usas para nada mas
docker builder prune                   # cache de compilacion, pregunta antes
```

```
borrada existencias:1.0.1
borrada existencias:1.0.0
borrada existencias:original
```
