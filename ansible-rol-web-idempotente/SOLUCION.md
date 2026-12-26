# Solución

## 1. Por qué la segunda ejecución del script rompe nginx

Porque `sed -i '/http {/a \        server_tokens off;'` no comprueba nada: añade la línea detrás de `http {` cada vez que se ejecuta. Tras dos ejecuciones hay dos `server_tokens off;` seguidos y nginx no admite directivas repetidas en el mismo bloque:

```
"server_tokens" directive is duplicate in /etc/nginx/nginx.conf:14
```

La primera vez no se nota porque el proceso de nginx que ya estaba en marcha sigue con la configuración que cargó al arrancar, y el script de arranque de Ubuntu hace `nginx -t` antes de reiniciar y aborta si falla. El fallo aparece cuando nginx tiene que arrancar desde cero, por ejemplo tras reiniciar el servidor. Es el peor momento para descubrirlo, porque no hay ningún cambio reciente al que echarle la culpa.

En el playbook ingenuo, además, `ln -s` falla la segunda vez porque el enlace existe. Ese error es casi una suerte: para el playbook antes del `service nginx restart`.

El rol lo resuelve con `lineinfile` y una `regexp` que encuentra la línea esté comentada o no. Si existe, la sustituye; si no, la añade. Un detalle: si ya hay varias líneas que encajan, `lineinfile` solo sustituye la última, así que no limpia un fichero que ya esté roto. Por eso en el paso 5 se rehacen los servidores en vez de pasar el rol encima.

## 2. `shell: apt-get install` frente al módulo `apt`

El resultado en el disco es el mismo. La diferencia es lo que Ansible sabe:

- `shell` lanza un comando y solo conoce su código de salida. No sabe si ha cambiado algo, así que siempre informa `changed`. Eso estropea el recuento, dispara los handlers que dependan de esa tarea en cada pasada y hace imposible saber si un servidor ha derivado.
- `apt` consulta primero el estado del paquete. Si ya está instalado, devuelve `ok` sin ejecutar nada. Además soporta `--check` (dice qué instalaría sin instalarlo) y gestiona la caché con `update_cache` y `cache_valid_time`.

En general, antes de escribir `shell` o `command` hay que buscar si existe un módulo. Cuando no lo hay y hace falta un comando, se le indica a Ansible cuándo ha cambiado algo (`changed_when`), o cuándo no hace falta ejecutarlo (`creates:` o `removes:`).

## 3. Por qué el handler no se ejecuta en la segunda pasada

Un handler solo se ejecuta si alguna tarea con `notify` ha devuelto `changed`. En la segunda pasada todas las tareas devuelven `ok`, nadie lo avisa y nginx no se recarga. Eso es lo que se quiere: recargar sin motivo no aporta nada y en un servicio con mucho tráfico tiene un coste.

Si una tarea falla después de que la plantilla haya cambiado, como en el paso 11, el handler queda avisado pero no se ejecuta: Ansible saca al servidor de la ejecución en cuanto falla y los handlers pendientes se pierden. En el lab es justo lo que conviene, porque la configuración nueva está rota. Pero hay un caso traicionero: si la tarea que falla no tiene que ver con la configuración (por ejemplo, un `uri` que no responde), el cambio queda escrito en el disco y en la siguiente pasada la plantilla ya no sale `changed`, así que nadie vuelve a avisar al handler y nginx sigue con la configuración vieja. Para eso existen `--force-handlers` y la opción `force_handlers: true` del play, que ejecutan los handlers avisados aunque algo falle.

## 4. `diff: false` y `no_log: true` en el fragmento con la clave

Sin `diff: false`, `ansible-playbook --check --diff` imprimiría el contenido antiguo y el nuevo del fichero, es decir, la clave buena y la que hubiera en el servidor. Esa salida acaba en terminales compartidas, en capturas y en los logs de un pipeline de CI que se guardan semanas.

`no_log: true` va un paso más allá: oculta los argumentos y el resultado de la tarea en cualquier nivel de detalle, incluido `-vvv`, donde Ansible enseña lo que manda a cada módulo. El precio es que, si la tarea falla, el error tampoco se ve. Para depurar se puede quitar un momento y volver a ponerlo.

Por eso la clave está en un fichero aparte (`snippets/tienda-api.conf`) y no dentro de la plantilla del sitio: si estuviera en `tienda.conf`, ocultar el diff de la clave obligaría a ocultar también el del resto de la configuración, y se perdería la detección de cambios del paso 10.

## 5. Qué pasa cuando falla `web1` en el paso 11

`serial: 1` hace que el play se ejecute servidor a servidor, como si fueran dos plays seguidos. `max_fail_percentage: 0` dice que con un solo fallo en una tanda se para todo. Así que `web2` no se toca: ni siquiera aparece en el `PLAY RECAP`. Sin `serial`, Ansible habría ejecutado cada tarea en los dos a la vez y los dos tendrían la plantilla rota en el disco.

`web1` sigue sirviendo, porque `nginx -t` ha fallado antes de que se ejecutara el handler de recarga, y el nginx en marcha mantiene la configuración anterior. Pero el fichero del disco está mal y el servidor está en un estado frágil: cualquier reinicio de nginx lo deja caído. Hay que corregir el valor y pasar el rol enseguida, que es lo que se hace al final del paso.

Con un balanceador delante, la práctica habitual es sacar el servidor del balanceador antes de cambiarlo y meterlo de nuevo solo si la comprobación final pasa. Es el reto 4.
