# Docker Compose para una API y su base de datos

Un `docker compose down` de rutina y los pedidos de la tienda desaparecen. En este lab se reproduce el fallo, se rescatan los datos (siguen en el disco, aunque no lo parezca) y se reescribe el `compose.yaml` para que arranque en orden, conserve los datos, no enseñe la base de datos a toda la red y no lleve contraseñas escritas. Al final hay copias de seguridad que se prueban restaurándolas.

Nivel: intermedio. Viene bien haber hecho antes el [lab de Dockerfile](../dockerfile-imagen-pequena-segura/README.md). No hace falta saber Python ni mucho SQL.

## El escenario

La tienda online de los labs anteriores (ficticia) tiene una API de pedidos en Python con PostgreSQL detrás. El proveedor lo dejó montado en un servidor con `compose.original.yaml`. El viernes alguien hizo `docker compose down` y `up` para "reiniciarlo todo" y la lista de pedidos apareció vacía. Además:

- cuando se monta desde cero, la API no arranca a la primera y hay que lanzar `up` otra vez;
- una revisión de la red ha encontrado el puerto de PostgreSQL abierto en el servidor;
- nadie sabe si hay copias.

Preguntas (respuestas en [SOLUCION.md](SOLUCION.md)):

1. ¿Dónde estaban los pedidos después del `down`? ¿Qué comando los habría borrado de verdad?
2. Si `depends_on` ya decía que la API depende de la base, ¿por qué arrancaba antes de tiempo?
3. ¿Por qué el puerto 5432 se ve desde fuera aunque el cortafuegos del servidor (ufw) no lo permita?
4. ¿Qué gana la tienda con que la API no se conecte como `postgres`?
5. Has cambiado `01-esquema.sql` y reiniciado, y la tabla sigue igual. ¿Por qué?

## Requisitos

- Docker Engine con el plugin de Compose v2 (`docker compose version`). Si solo tienes `docker-compose`, con guion, es la versión 1, que ya no se mantiene.
- `curl` y `openssl`, y los puertos 8080 y 5432 libres.
- Conexión la primera vez, para descargar `postgres:16-bookworm` y `python:3.12-slim-bookworm`.

Sobre las salidas: son de ejecuciones reales con Docker 29.10 y Compose 5.8, recortadas donde se indica con `...`. La máquina de pruebas no tenía acceso a Docker Hub, así que las dos imágenes base se sustituyeron por otras locales con el mismo PostgreSQL 16 y Python 3.12, y un script de arranque que imita al de la imagen oficial. Con las oficiales puede cambiar alguna línea de log y los tiempos, y verás más variables de entorno en los `docker inspect`.

## Qué hay en la carpeta

| Fichero | Para qué |
|---|---|
| `compose.original.yaml` | El montaje del proveedor, con los fallos. |
| `compose.yaml` | El corregido. |
| `api/` | La API (`app.py`), su `Dockerfile` y sus dependencias. |
| `db/inicio/` | Lo que ejecuta PostgreSQL al crear la base: tabla y usuario de la API. |
| `db/migraciones/002-notas.sql` | Un cambio de esquema posterior. |
| `scripts/crear_secretos.sh` | Genera las contraseñas en `secretos/`, que está en `.gitignore`. |
| `scripts/copia.sh`, `scripts/probar_copia.sh` | Copia con `pg_dump` y restauración en un contenedor desechable. |
| `scripts/comprobar.sh` | Nueve comprobaciones sobre el montaje en marcha. |
| `scripts/limpiar.sh` | Lo borra todo, datos incluidos. Pide confirmación. |
| `ejemplo-workflow/ci.yml` | Lo mismo en GitHub Actions. |

## Pasos

Todos los comandos se lanzan desde la carpeta del lab.

### 1. Arrancar el montaje original

```bash
docker compose -f compose.original.yaml up -d --build
docker compose -f compose.original.yaml ps -a --format 'table {{.Service}}\t{{.Status}}\t{{.Ports}}'
docker compose -f compose.original.yaml logs --no-log-prefix api
```

```
SERVICE   STATUS                     PORTS
api       Exited (1) 4 seconds ago   
db        Up 5 seconds               0.0.0.0:5432->5432/tcp
no puedo conectar con la base de datos: connection failed: connection to server at "172.18.0.2", port 5432 failed: Connection refused
	Is the server running on that host and accepting TCP/IP connections?
```

`-f` elige el fichero; sin él Compose usa `compose.yaml`. `-d` deja los contenedores en segundo plano y `--build` construye la imagen de la API. En `ps` la opción importante es `-a`: sin ella solo salen los contenedores en marcha y la API, que se ha caído, ni aparecería.

El nombre `db` se ha resuelto bien (a 172.18.0.2), porque Compose crea una red con DNS interno donde cada servicio se llama como en el fichero. Lo que falla es que detrás no hay nadie escuchando todavía: PostgreSQL está creando sus ficheros. `depends_on: - db` solo garantiza que el contenedor se ha lanzado, no que el programa de dentro esté listo.

Con un segundo `up` funciona, porque la base ya ha tenido tiempo:

```bash
docker compose -f compose.original.yaml up -d
curl -s -d '{"sku":"CAM-001","unidades":2}' http://localhost:8080/pedidos
curl -s -d '{"sku":"CAM-002","unidades":1}' http://localhost:8080/pedidos
curl -s -d '{"sku":"TAZ-007","unidades":6}' http://localhost:8080/pedidos
curl -s http://localhost:8080/pedidos
```

```
{"id": 1}
{"id": 2}
{"id": 3}
[{"id": 1, "sku": "CAM-001", "unidades": 2}, {"id": 2, "sku": "CAM-002", "unidades": 1}, {"id": 3, "sku": "TAZ-007", "unidades": 6}]
```

`curl -d` manda un POST con ese cuerpo. `-s` quita la barra de progreso.

### 2. Perder los pedidos

```bash
docker compose -f compose.original.yaml down
docker compose -f compose.original.yaml up -d db
sleep 5
docker compose -f compose.original.yaml up -d
sleep 2
curl -s http://localhost:8080/pedidos
```

```
[]
```

`down` no es "parar": borra los contenedores y la red. Para parar sin borrar está `stop`. El contenedor nuevo de PostgreSQL ha encontrado su directorio de datos vacío y ha creado una base desde cero.

### 3. Encontrar los datos viejos

Antes de tocar nada más, mira qué volúmenes hay. No ejecutes `docker volume prune` ni `docker system prune --volumes` mientras buscas datos: borrarían justo lo que quieres recuperar.

```bash
docker volume ls
docker volume ls -q -f dangling=true
```

```
DRIVER    VOLUME NAME
local     a2922d826fc506afc3e5a68cde233c7fe30192a4e037381c5edd8278cf2a436d
local     d473063c0abe41ed241b4f9c4f2ba6be298c5ed04855aa7af47850c9db1b383b
a2922d826fc506afc3e5a68cde233c7fe30192a4e037381c5edd8278cf2a436d
```

El fichero del proveedor no declara ningún volumen para los datos y aun así hay dos. La imagen de PostgreSQL lleva en su Dockerfile `VOLUME /var/lib/postgresql/data`, y cuando nadie monta nada ahí, Docker crea un volumen anónimo con un nombre aleatorio. Cada contenedor nuevo estrena el suyo. `down` no los borra (haría falta `-v`), así que el viejo sigue en el disco sin que nadie lo use. Eso es lo que filtra `dangling=true`.

En tu máquina puede haber más volúmenes huérfanos de otras cosas. La fecha ayuda a elegir:

```bash
VIEJO=a2922d82...   # el nombre completo del tuyo
docker volume inspect -f '{{.CreatedAt}} {{json .Labels}}' "$VIEJO"
```

```
2026-12-20T15:29:44+01:00 {"com.docker.volume.anonymous":""}
```

### 4. Rescatarlos

Se monta ese volumen en un PostgreSQL aparte y se saca la tabla a un fichero:

```bash
docker run -d --name rescate --network none -v "$VIEJO:/var/lib/postgresql/data" postgres:16-bookworm
sleep 3
docker exec rescate psql -U postgres -d tienda -c 'SELECT id, sku, unidades FROM pedidos'
docker exec rescate pg_dump -U postgres -d tienda --data-only --table=pedidos > rescate.sql
docker rm -f rescate
```

```
 id |   sku   | unidades 
----+---------+----------
  1 | CAM-001 |        2
  2 | CAM-002 |        1
  3 | TAZ-007 |        6
(3 rows)
```

Ahí están. `--network none` deja el contenedor sin red, que para mirar no hace falta. No he pasado `POSTGRES_PASSWORD` porque solo se usa al crear una base, y esta ya existe. Tiene que ser la misma versión mayor de PostgreSQL: la 17 se negaría a abrir un directorio creado por la 16.

`--data-only` saca las filas sin el `CREATE TABLE`, porque la base nueva ya traerá la tabla. Si abres `rescate.sql` verás al final un `setval`: deja el contador de identificadores en 3 para que el siguiente pedido sea el 4 y no choque con los que hay.

Ojo: con datos de verdad, lo primero sería copiar el volumen y trabajar sobre la copia, porque PostgreSQL escribe en él nada más arrancar.

### 5. Ver qué más está mal

```bash
ss -ltn | grep -E ':(5432|8080) '
docker inspect -f '{{json .Config.Env}}' pedidos-original-api-1
```

```
LISTEN 0      4096         0.0.0.0:5432       0.0.0.0:*          
LISTEN 0      4096         0.0.0.0:8080       0.0.0.0:*          
["PGDATABASE=tienda","PGHOST=db","PGPASSWORD=tienda","PGUSER=postgres",...]
```

`ss -ltn` lista los puertos TCP en escucha sin traducir números a nombres. `0.0.0.0` es "en todas las interfaces", o sea, cualquiera que llegue al servidor puede probar contraseñas contra PostgreSQL. La contraseña es `tienda`, está en el repositorio y es la del superusuario.

Publicar ese puerto no hace falta para que la API funcione: los contenedores de una misma red se ven entre ellos sin `ports`. Esa sección solo sirve para entrar desde fuera.

Apaga el montaje original, que el nuevo usa el mismo puerto 8080:

```bash
docker compose -f compose.original.yaml down
```

### 6. Leer el compose.yaml corregido

Ábrelo al lado. Esto es lo que cambia y por qué:

| Problema | En `compose.yaml` |
|---|---|
| Los datos dependen del contenedor | Volumen con nombre, `datos-pg`. Cada contenedor nuevo recibe el mismo. |
| La API arranca antes que la base | `healthcheck` en `db` y `condition: service_healthy` en la API. |
| Si la API se cae, se queda caída | `restart: unless-stopped`. |
| Base accesible desde fuera | Sin `ports`, en una red `internal: true`. |
| API abierta a toda la red | `127.0.0.1:8080:8080`. Delante iría un nginx con TLS. |
| Contraseña en el fichero | `secrets`: se montan en `/run/secrets/` y se leen con `..._FILE`. |
| La API es superusuario | Usuario `api`, que solo puede leer e insertar en `pedidos`. |
| Logs sin límite | Rotación, tres ficheros de 10 MB por contenedor. |

El healthcheck de la base tiene truco. Lo que más se ve por ahí es `pg_isready -U postgres`, que pregunta por el socket local. Durante la creación de la base, la imagen levanta un PostgreSQL temporal que escucha solo en ese socket para ejecutar los scripts de `db/inicio`, y `pg_isready` contesta que todo va bien cuando todavía no se puede conectar nadie. Se comprueba con un script de inicio lento:

```bash
mkdir -p /tmp/lento && echo 'SELECT pg_sleep(8);' > /tmp/lento/lento.sql
docker run -d --name trampa -e POSTGRES_PASSWORD=x \
    -v /tmp/lento/lento.sql:/docker-entrypoint-initdb.d/lento.sql:ro postgres:16-bookworm
sleep 4
docker exec trampa pg_isready -U postgres
docker exec trampa pg_isready -h 127.0.0.1 -U postgres
docker rm -f -v trampa
```

```
/var/run/postgresql:5432 - accepting connections
127.0.0.1:5432 - no response
```

Con `-h 127.0.0.1` la prueba va por TCP, como la API, y no da positivo hasta que arranca el PostgreSQL definitivo. Si en tu máquina las dos dicen `no response`, es que aún no ha llegado a los scripts: repite con un `sleep` algo mayor.

### 7. Crear los secretos y levantarlo

```bash
./scripts/crear_secretos.sh
docker compose config --quiet
docker compose up -d --build --wait
docker compose ps --format 'table {{.Service}}\t{{.Status}}\t{{.Ports}}'
```

```
creado     secretos/clave_admin.txt
creado     secretos/clave_api.txt
...
 Container pedidos-db-1 Started 
 Container pedidos-db-1 Waiting 
 Container pedidos-db-1 Healthy 
 Container pedidos-api-1 Starting 
...
SERVICE   STATUS                    PORTS
api       Up 5 seconds (healthy)    127.0.0.1:8080->8080/tcp
db        Up 11 seconds (healthy)   5432/tcp
```

`config --quiet` valida el fichero sin levantar nada. `--wait` no devuelve el control hasta que todos los healthchecks están bien, y sale con error si alguno no llega. En un script de despliegue es la diferencia entre "he lanzado los contenedores" y "funciona". Fíjate en el orden: la API no empieza hasta que la base está `Healthy`.

El `5432/tcp` de `db`, sin dirección delante, solo informa de que la imagen declara ese puerto. No está publicado.

Los ficheros de `secretos/` tienen permisos 644 y parece un descuido, pero no lo es. Compose monta el fichero del anfitrión tal cual, con su dueño y sus permisos, y la API corre con el uid 10001, que con un 600 no podría leerlo. Lo que protege en el anfitrión es la carpeta, que es 700.

### 8. Devolver los pedidos a su sitio

```bash
docker compose exec -T db psql -U postgres -d tienda -v ON_ERROR_STOP=1 < rescate.sql
curl -s http://localhost:8080/pedidos
curl -s -d '{"sku":"CAM-001","unidades":1}' http://localhost:8080/pedidos
```

```
...
COPY 3
...
[{"id": 1, "sku": "CAM-001", "unidades": 2}, {"id": 2, "sku": "CAM-002", "unidades": 1}, {"id": 3, "sku": "TAZ-007", "unidades": 6}]
{"id": 4}
```

`exec` ejecuta algo dentro de un contenedor en marcha. La `-T` quita el terminal, necesario cuando la entrada viene de un fichero. `ON_ERROR_STOP=1` hace que `psql` pare en el primer error en vez de seguir y acabar como si nada.

Ahora el mismo `down` y `up` del viernes:

```bash
docker compose down
docker compose up -d --wait
curl -s http://localhost:8080/pedidos
docker compose logs --no-log-prefix db | grep -i skipping
```

```
[{"id": 1, "sku": "CAM-001", "unidades": 2}, {"id": 2, "sku": "CAM-002", "unidades": 1}, {"id": 3, "sku": "TAZ-007", "unidades": 6}, {"id": 4, "sku": "CAM-001", "unidades": 1}]
PostgreSQL Database directory appears to contain a database; Skipping initialization
```

### 9. Comprobar que cada uno puede lo justo

Intenta borrar los pedidos desde la propia API, como haría alguien que hubiera conseguido ejecutar código en ella:

```bash
docker compose exec api python -c "
import app
with app.conectar() as c: c.execute('DELETE FROM pedidos')" 2>&1 | tail -1
docker compose exec api touch /app/x
docker network inspect -f '{{.Name}} {{.Internal}}' pedidos_datos pedidos_frontal
docker inspect -f '{{json .Config.Env}}' pedidos-api-1
```

```
psycopg.errors.InsufficientPrivilege: permission denied for table pedidos
touch: cannot touch '/app/x': Read-only file system
pedidos_datos true
pedidos_frontal false
["PGDATABASE=tienda","PGHOST=db","PGPASSWORD_FILE=/run/secrets/clave_api","PGUSER=api",...]
```

En una red `internal` los contenedores no tienen puerta de enlace: la base no puede salir a Internet ni publicar puertos aunque alguien añada un `ports`. Mientras esté solo en esa red, claro.

La contraseña ya no aparece en `docker inspect`, solo la ruta. Quien sea root en el servidor puede leerla igualmente; lo que se evita es que acabe en Git, en un pantallazo o en el volcado de variables de un informe de errores.

### 10. Romperlo a propósito

Primero la base:

```bash
docker compose stop db
curl -s -i http://localhost:8080/pedidos
docker compose start db
sleep 1
curl -s http://localhost:8080/pedidos
```

```
HTTP/1.0 503 Service Unavailable
...
{"error": "base de datos no disponible"}
...
[{"id": 1, "sku": "CAM-001", "unidades": 2}, ...]
```

`depends_on` solo actúa al arrancar. Si la base se cae un martes a las once, es la aplicación la que tiene que aguantarlo. Esta abre una conexión por petición, contesta 503 mientras no hay base y se recupera sola. (Con mucho tráfico haría falta un pool de conexiones.)

Ahora la API. Se mata el proceso desde el anfitrión, para imitar un fallo, porque un `docker kill` cuenta como parada manual y Docker no lo reiniciaría:

```bash
sudo kill -9 "$(docker inspect -f '{{.State.Pid}}' pedidos-api-1)"
sleep 2
docker inspect -f '{{.RestartCount}} {{.State.Status}}' pedidos-api-1
```

```
1 running
```

Con Docker Desktop (Windows o macOS) ese PID está dentro de su máquina virtual y el `kill` no lo encontrará.

Ojo con una confusión frecuente: `restart` reacciona cuando el proceso termina, no cuando el contenedor sale `unhealthy`. Docker por sí solo no reinicia un contenedor que está colgado pero vivo. Eso ya lo hacen Swarm o Kubernetes.

### 11. Cambiar el esquema sin perder nada

Piden un campo de notas. Editar `db/inicio/01-esquema.sql` no sirve, porque esos scripts solo se ejecutan con el directorio de datos vacío (el `Skipping initialization` del paso 8). Se aplica una migración:

```bash
docker compose exec -T db psql -U postgres -d tienda < db/migraciones/002-notas.sql
docker compose exec -T db psql -U postgres -d tienda < db/migraciones/002-notas.sql
```

```
ALTER TABLE
NOTICE:  column "notas" of relation "pedidos" already exists, skipping
ALTER TABLE
```

La segunda vez no rompe nada gracias a `IF NOT EXISTS`. La columna lleva valor por defecto para que la API actual, que no la conoce, siga insertando. Primero se amplía la base y luego se despliega el código que lo usa, así se puede volver atrás con el código sin tocar los datos. En un proyecto real llevaría la cuenta una herramienta como Flyway o Alembic.

### 12. Copia, restauración y comprobación final

El volumen protege de un `down`, no de un `DELETE` sin `WHERE` ni de un disco roto.

```bash
./scripts/copia.sh
./scripts/probar_copia.sh copias/tienda-20261220-153114.dump
./scripts/comprobar.sh
```

```
copias/tienda-20261220-153114.dump (2646 bytes)
restaurada: 4 pedidos
OK   la base de datos esta sana
OK   la API esta sana
OK   la API responde en /pedidos
OK   la API solo escucha en 127.0.0.1
OK   la base no publica puertos
OK   la red de datos es interna
OK   los datos estan en un volumen con nombre
OK   las contrasenas no estan en el entorno
OK   el usuario api no puede borrar pedidos

fallos: 0
```

`pg_dump -Fc` hace una copia coherente con la base en marcha, comprimida. Copiar a pelo los ficheros del volumen mientras PostgreSQL escribe puede dar una copia que no arranca. `probar_copia.sh` la restaura en un contenedor sin red y cuenta los pedidos, que es la única manera de saber si sirve. Faltaría sacar las copias de este servidor, porque si se pierde la máquina se pierden las dos cosas.

`comprobar.sh` sale con código 1 si algo falla. Para verlo, añade `ports: ["5433:5432"]` a `db` y mete también `frontal` en sus redes, haz `up -d` y vuelve a lanzarlo:

```
MAL  la base no publica puertos
```

## Retos

1. Crea un `compose.override.yaml` para desarrollo que monte `api/app.py` desde tu carpeta y publique la base en `127.0.0.1:5432`. Compose lo aplica solo. Mira el resultado con `docker compose config` y piensa cómo evitar que se use en producción.
2. Pon un nginx delante de la API, en la red `frontal`, y quita el `ports` de la API.
3. Cambia la contraseña del usuario `api` con todo en marcha. Pista: cambiar el fichero no basta, también hace falta un `ALTER ROLE`.
4. Programa `copia.sh` con un timer de systemd y borra las copias de más de 14 días, pero nunca la última que se haya podido restaurar.
5. Pasa de PostgreSQL 16 a 17 sin perder los pedidos. Cambiar la etiqueta de la imagen no funciona. Averigua qué dice el log y hazlo con volcado y restauración.

## Problemas típicos

| Síntoma | Causa probable |
|---|---|
| `bind source path does not exist: .../secretos/clave_admin.txt` | No has lanzado `crear_secretos.sh`. |
| La API se reinicia sin parar con `Permission denied: '/run/secrets/clave_api'` | El fichero del secreto es 600 y el uid del contenedor no puede leerlo. |
| `password authentication failed for user "api"` | Has regenerado los secretos con el volumen ya creado. La contraseña buena es la que se guardó en la base el primer día. |
| La base sale `healthy` pero falta la tabla o el usuario `api` | Falló un script de `db/inicio`. El contenedor se reinició, vio el directorio con datos y se saltó el resto. Mira el principio de `docker compose logs db`, arregla la causa y, si no hay datos que conservar, `docker compose down -v` y `up`. |
| `port is already allocated` | Sigue en marcha el montaje original, u otro programa usa el 8080. |
| Has cambiado `app.py` y no se nota | Falta `--build`. |

## Limpiar

```bash
./scripts/limpiar.sh
docker volume ls -q -f dangling=true
```

El script hace `down -v` de los dos montajes, que sí borra los volúmenes, y elimina las imágenes construidas, los secretos y `rescate.sql`. No toca `copias/`.

Los volúmenes anónimos de los pasos 1 y 2 ya no pertenecen a ningún contenedor y hay que borrarlos por su nombre con `docker volume rm NOMBRE`. Comprueba antes que son los de este lab.
