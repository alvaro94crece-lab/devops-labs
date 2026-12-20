# Solución

## 1. Dónde estaban los pedidos

En un volumen anónimo. La imagen de PostgreSQL declara `VOLUME /var/lib/postgresql/data`, así que Docker crea uno aunque el compose no diga nada. `docker compose down` borra el contenedor y deja el volumen huérfano; el contenedor siguiente estrena otro, vacío.

Los habría borrado `docker compose down -v`, que elimina los volúmenes con nombre del fichero y los anónimos de sus contenedores. También un `docker volume prune` posterior, que por defecto se lleva los anónimos que no usa nadie. Muchos servidores tienen un `prune` programado para liberar disco, y por eso hay que buscar los datos antes de que pase.

Con el volumen con nombre, `down` y `up` son inofensivos. `down -v` sigue siendo destructivo, y para eso están las copias.

## 2. Por qué `depends_on` no bastaba

La forma corta equivale a `condition: service_started`: espera a que el contenedor esté lanzado. Entre eso y aceptar conexiones, PostgreSQL tiene que crear el directorio de datos, arrancar en modo temporal, ejecutar los scripts de inicio, parar y arrancar de verdad. La API tarda menos que todo eso y, como no tenía `restart`, se quedaba caída.

Con `service_healthy` se espera al healthcheck. Hace falta que el healthcheck pregunte lo mismo que va a hacer el cliente, de ahí el `-h 127.0.0.1`. La otra mitad es que la aplicación aguante que la base desaparezca después, porque `depends_on` no vigila nada una vez arrancado todo.

Lo que no es una solución es un `sleep 10` en el arranque: falla el día que el disco va lento y hace perder el tiempo todos los demás.

## 3. El puerto y ufw

Docker redirige los puertos publicados con sus propias reglas de NAT. El paquete cambia de destino antes de llegar a la cadena de entrada y pasa por la de reenvío hacia el contenedor, mientras que ufw pone sus reglas para el servidor en la de entrada. El tráfico nunca pasa por ahí, y `ufw status` sigue diciendo que el 5432 está cerrado.

Lo más sencillo es no publicarlo. Si hay que hacerlo, en `127.0.0.1`, y quien necesite entrar que use un túnel SSH. Si de verdad tiene que estar en la red, las restricciones van en la cadena `DOCKER-USER`, que es la que Docker deja para eso cuando trabaja con iptables, o en el cortafuegos del proveedor.

## 4. El usuario `api`

Limita lo que consigue quien encuentre un fallo en la API. Con `postgres` podría borrar tablas, leer las demás bases, crear usuarios y ejecutar comandos en el contenedor de la base con `COPY ... TO PROGRAM`. Con `api` puede leer pedidos y añadir pedidos. Sigue siendo un problema, porque puede leerlos todos, pero no es el mismo.

De paso protege de errores propios: una migración lanzada sin querer desde la aplicación falla por permisos.

## 5. El esquema que no cambia

Los scripts de `/docker-entrypoint-initdb.d` se ejecutan solo cuando el directorio de datos está vacío. Con el volumen ya creado se ignoran, y en el log aparece `Skipping initialization`. Los cambios van en migraciones que se aplican sobre la base existente.

Tiene una cara peor. Si un script falla a mitad, el contenedor termina con error, pero el directorio ya no está vacío. Con `restart: unless-stopped` arranca otra vez, se salta la inicialización y queda una base a medias que el healthcheck da por buena. Se ve poniendo `chmod 600 secretos/clave_api.txt` antes del primer `up`:

```
/docker-entrypoint-initdb.d/02-usuario-api.sh: line 15: /run/secrets/clave_api: Permission denied
PostgreSQL Database directory appears to contain a database; Skipping initialization
```

Después de un fallo así hay que borrar el volumen con `down -v` y empezar de nuevo.

## Resumen del cambio

| | Original | Corregido |
|---|---|---|
| Tras `down` y `up` | Base vacía | Los pedidos siguen |
| Primer arranque | La API se cae | Espera a la base |
| Puerto 5432 | En todas las interfaces | Sin publicar |
| Usuario de la API | `postgres` (superusuario) | `api`: leer e insertar |
| Contraseña | En el fichero, en Git | En un secreto fuera de Git |
| Copias | Ninguna | `pg_dump` con restauración probada |

## Reto 3

Genera la clave nueva, cámbiala en la base y después en el fichero. Entre un paso y otro las peticiones fallan unos instantes:

```bash
nueva=$(openssl rand -hex 24)
echo "ALTER ROLE api PASSWORD '$nueva';" | docker compose exec -T db psql -U postgres -d tienda
echo "$nueva" > secretos/clave_api.txt
```

La API lee el fichero en cada conexión, así que no hace falta reiniciarla, siempre que se escriba sobre el mismo fichero. Un editor que guarde creando otro y renombrándolo deja al contenedor mirando el antiguo, porque el montaje apunta al fichero y no al nombre. Para hacerlo sin corte se usan dos usuarios y se alterna entre ellos.
