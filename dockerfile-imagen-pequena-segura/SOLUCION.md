# Solución

## 1. Cómo salió el token de la imagen

`COPY . .` metió el `.env` en una capa. Las capas no se modifican nunca: el `RUN rm -f .env` creó otra encima con una marca que dice "este fichero ya no está". El contenedor ve el resultado de superponerlas y por eso `ls` no lo enseña, pero la capa con el fichero se guarda, se sube al registro y se descarga igual que las demás. Con acceso de lectura al registro basta un `docker save` y abrir un tar.

Habría funcionado borrarlo en el mismo `RUN` que lo crea, porque la capa se guarda al terminar la instrucción. Aquí no se puede, porque lo crea un `COPY`. La solución es que no entre: `.dockerignore` y copiar ficheros por su nombre.

Lo mismo pasa con un `ARG TOKEN` o un `ENV TOKEN`: se ven en `docker history` o en `docker inspect`, sin abrir ninguna capa.

## 2. Los diez segundos y el 137

El PID 1 era `sh arrancar.sh` y la API era su hija. `docker stop` manda SIGTERM solo al PID 1. La shell no lo reenvía, y como es PID 1 y no tiene un manejador para esa señal, el núcleo la descarta. A los diez segundos llega SIGKILL, que no se puede ignorar, y 128 + 9 = 137.

Se arregla de tres maneras, de mejor a peor: poner el programa directamente en `ENTRYPOINT` en forma exec; terminar el script con `exec ./api`; o arrancar con `docker run --init`, que pone un proceso mínimo como PID 1 que reenvía señales. En este caso concreto `--init` no bastaría, porque reenviaría la señal a `sh` y no a la API: `sh` moriría y la API acabaría igualmente a la fuerza.

Un 137 también aparece cuando el núcleo mata un proceso por falta de memoria. Para distinguirlos: `docker inspect -f '{{.State.OOMKilled}}'`.

## 3. Sin shell

Ganas superficie de ataque pequeña. Muchas explotaciones acaban en "ejecuta `sh -c` con esto"; si no hay `sh`, ni `curl`, ni gestor de paquetes, ese camino se corta y el atacante tiene que traerse todo. También bajan los avisos del escáner: no puede haber un CVE en un paquete que no está. No convierte en segura una aplicación con fallos, solo hace que el fallo dé para menos.

Pierdes poder entrar a mirar. Se compensa con buenos logs, métricas y contenedores de depuración enganchados al que falla (`kubectl debug -it POD --image=busybox --target=CONTENEDOR`).

## 4. Por qué `go.mod` va antes

Por la caché. La capa de `go mod download` depende de lo que se copió antes de ella. Si solo se ha copiado `go.mod`, se reutiliza mientras no cambien las dependencias, que es casi siempre. Si se hubiera copiado también el código, cada commit volvería a descargarlas. En esta API no hay dependencias y no se nota (`no module dependencies to download`), pero el orden es el mismo que con `package.json` o `requirements.txt`, donde son minutos.

## 5. Qué hacer con el token

Darlo por robado. Lo primero es revocarlo y pedir otro, antes incluso de tocar el Dockerfile: mientras sea válido, da igual lo limpia que esté la imagen nueva.

Después, borrar del registro todas las etiquetas construidas con el Dockerfile viejo (no solo la última), sabiendo que quien ya la descargó la conserva. Pedir al proveedor el registro de usos del token para saber desde cuándo y qué se hizo. Y pasar el nuevo en tiempo de ejecución, con `--env-file` como mínimo.

Para que no se repita: `buscar_en_capas.sh` o un escáner de secretos en el pipeline, que impida subir la imagen si encuentra algo.

## Resumen del cambio

| | Original | Corregida |
|---|---|---|
| En disco | 1,08 GB | 9,45 MB |
| Descarga | 256 MB | 2,83 MB |
| Usuario | root | 65532 |
| Token en las capas | sí | no |
| Parada | 10 s, código 137 | inmediata, código 0 |
| Tests | no | obligatorios para construir |

## Reto 3

Cambiar la última línea de `arrancar.sh` de `./api` a `exec ./api`.
