# Ansible: de un script de bash a un rol idempotente

El proveedor dejó un script que monta los servidores web de la tienda. Funciona la primera vez, a la segunda deja nginx con una configuración que no arranca y además lleva la clave de la API escrita dentro. En este lab se pasa ese script a Ansible primero tal cual, para ver por qué no basta, y después a un rol que se puede lanzar cien veces sin romper nada, con la clave cifrada, detección de cambios hechos a mano y despliegue servidor a servidor.

Nivel: intermedio. Hace falta soltura con la terminal y haber visto nginx alguna vez. Docker solo se usa para tener dos "servidores" en tu máquina; no hace falta haber hecho los labs anteriores.

## El escenario

La tienda online ficticia de los labs anteriores tiene dos servidores web, `web1` y `web2`, con nginx sirviendo la portada y pasando lo que llega a `/api/` a la API de pedidos de la red interna. Los montó el proveedor con `heredado/preparar_web.sh`. Desde entonces:

- alguien volvió a lanzar el script en `web1` "para asegurarse" y, tras un reinicio, nginx no arrancó;
- `web2` lleva un tiempo con un `client_max_body_size` distinto que nadie recuerda haber puesto;
- la clave con la que nginx se identifica ante la API está en el script, que está en un repositorio compartido.

El equipo quiere pasar a Ansible. La primera propuesta fue `heredado/playbook-ingenuo.yml`, que copia el script línea a línea.

Preguntas (respuestas en [SOLUCION.md](SOLUCION.md)):

1. ¿Por qué la segunda ejecución del script deja nginx sin poder arrancar, si la primera funcionó?
2. `shell: apt-get install -y nginx` y el módulo `apt` instalan lo mismo. ¿Qué diferencia hay para Ansible?
3. En la segunda pasada del rol, el handler `Recargar nginx` no se ejecuta. ¿Por qué? ¿Qué pasa con él si una tarea falla después de cambiar la plantilla?
4. ¿Por qué la tarea del fragmento con la clave lleva `diff: false` y `no_log: true`? ¿Qué se vería sin ellos?
5. En el paso 11, `web1` falla. ¿Qué pasa con `web2`? ¿Y la tienda deja de funcionar en `web1`?

## Requisitos

- Linux, macOS o WSL2 con Docker Engine y el plugin de Compose v2 (`docker compose version`).
- Ansible 2.15 o posterior. Lo más limpio es `pipx install ansible-core` y `pipx inject ansible-core ansible-lint`, o `pip install ansible-core ansible-lint` dentro de un entorno virtual.
- `ssh`, `ssh-keygen`, `curl` y `openssl`.
- Los puertos 2221, 2222, 8081 y 8082 de 127.0.0.1 libres.
- Conexión a Internet la primera vez: la imagen base es `ubuntu:24.04` y los servidores instalan nginx con apt.

Sobre las salidas: son de ejecuciones reales con ansible-core 2.22, ansible-lint 26.11 y Docker 29.10, recortadas donde pone `...`. La máquina de pruebas no tenía acceso a Docker Hub, así que `ubuntu:24.04` se sustituyó por una imagen local de Ubuntu 24.04 creada con debootstrap. nginx sí se instaló desde los repositorios de Ubuntu. Con la imagen oficial pueden cambiar los tiempos, algún aviso y los hashes; los `changed` y `ok` deberían salir iguales.

## Qué hay en la carpeta

| Fichero | Para qué |
|---|---|
| `entorno/Dockerfile`, `entorno/compose.yaml` | Los dos servidores: Ubuntu 24.04 con SSH, Python y un usuario `admin` con sudo. |
| `heredado/preparar_web.sh` | El script del proveedor, con sus fallos. |
| `heredado/playbook-ingenuo.yml` | El mismo script pasado a Ansible con tareas `shell`. |
| `ansible.cfg` | Configuración de Ansible para el lab: inventario, SSH, vault. |
| `inventario/hosts.yml` | Los dos servidores y cómo se llega a ellos. |
| `inventario/group_vars/web/vars.yml` | Variables comunes del grupo `web`. |
| `inventario/host_vars/web2.yml` | Lo que solo cambia en `web2`. |
| `inventario/vault.ejemplo.yml` | Plantilla del fichero de secretos. |
| `roles/web/` | El rol: tareas, handler, plantillas y valores por defecto. |
| `site.yml` | El playbook que aplica el rol de uno en uno y comprueba que la web responde. |
| `scripts/preparar_entorno.sh` | Genera la clave SSH del lab y levanta los servidores. |
| `scripts/comprobar.sh` | Nueve comprobaciones sobre los servidores, idempotencia incluida. |
| `scripts/limpiar.sh` | Lo desmonta. |

## Pasos

Todos los comandos se lanzan desde la carpeta del lab. Ansible lee `ansible.cfg` del directorio actual; si lo lanzas desde otro sitio no encontrará ni el inventario ni la clave.

### 1. Levantar los dos servidores

```bash
./scripts/preparar_entorno.sh
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
```

```
servidores listos: web1 (127.0.0.1:2221) y web2 (127.0.0.1:2222)
NAMES     STATUS         PORTS
web2      Up 6 seconds   127.0.0.1:2222->22/tcp, 127.0.0.1:8082->80/tcp
web1      Up 6 seconds   127.0.0.1:2221->22/tcp, 127.0.0.1:8081->80/tcp
```

El script crea una clave ed25519 en `entorno/claves/` (está en `.gitignore`), la mete en la imagen como `authorized_keys` del usuario `admin` y arranca los dos contenedores. Luego guarda sus huellas SSH en `./known_hosts` con `ssh-keyscan`.

Esto último es para no caer en lo que se ve en muchos tutoriales, `host_key_checking = False`. Desactivar la comprobación de huellas quita la pregunta molesta, pero también la protección contra un servidor suplantado. En `ansible.cfg` se le dice a SSH que use este `known_hosts` propio y listo.

Los contenedores imitan una VM recién entregada: hay SSH, hay `python3` y hay un usuario con sudo. Ansible no instala ningún agente en los servidores, pero sí necesita Python en ellos, porque lo que hace es copiar cada módulo (un programa en Python) por SSH, ejecutarlo y leer el JSON que devuelve.

### 2. El inventario y las primeras órdenes

```bash
ansible-inventory --graph
ansible web -m ansible.builtin.ping
```

```
@all:
  |--@ungrouped:
  |--@web:
  |  |--web1
  |  |--web2
web1 | SUCCESS => {
    "ansible_facts": {
        "discovered_interpreter_python": "/usr/bin/python3.12"
    },
    "changed": false,
    "ping": "pong"
}
web2 | SUCCESS => {
...
```

`inventario/hosts.yml` define el grupo `web` con los dos servidores. Como los dos están en tu máquina, `ansible_host` es 127.0.0.1 en ambos y lo que cambia es `ansible_port`. El nombre del inventario (`web1`) no tiene por qué coincidir con el de DNS; es como lo llamas tú en Ansible.

El módulo `ping` no es un ping ICMP: entra por SSH, comprueba que hay Python y responde `pong`. Si esto falla, nada de lo demás va a funcionar, así que es lo primero que miro siempre con un inventario nuevo.

Ahora la diferencia entre entrar y ser root:

```bash
ansible web -a id
ansible web -b -a id
```

```
web1 | CHANGED | rc=0 >>
uid=1000(admin) gid=1000(admin) groups=1000(admin)
web2 | CHANGED | rc=0 >>
uid=1000(admin) gid=1000(admin) groups=1000(admin)
web1 | CHANGED | rc=0 >>
uid=0(root) gid=0(root) groups=0(root)
web2 | CHANGED | rc=0 >>
uid=0(root) gid=0(root) groups=0(root)
```

`-a` sin `-m` usa el módulo `command`. `-b` (become) ejecuta con sudo. En un playbook es `become: true`. Fíjate en que pone `CHANGED` aunque `id` no cambie nada: `command` no tiene forma de saber qué hace el programa que lanza y, por si acaso, dice que ha cambiado algo. Esto vuelve a salir en el paso 4.

Para ver datos del sistema (los "facts") sin tocar nada:

```bash
ansible web1 -m ansible.builtin.setup -a 'filter=ansible_distribution*'
```

```
web1 | SUCCESS => {
    "ansible_facts": {
        "ansible_distribution": "Ubuntu",
        ...
        "ansible_distribution_release": "noble",
        "ansible_distribution_version": "24.04",
...
```

### 3. El script del proveedor, traducido tal cual

Lee `heredado/playbook-ingenuo.yml`. Cada línea de `preparar_web.sh` es una tarea `shell`. Lánzalo:

```bash
ansible-playbook heredado/playbook-ingenuo.yml
```

```
PLAY [Montar servidores web (versión ingenua)] *********************************

TASK [Gathering Facts] *********************************************************
ok: [web1]
ok: [web2]

TASK [Instalar nginx] **********************************************************
changed: [web2]
changed: [web1]
...
TASK [Reiniciar nginx] *********************************************************
changed: [web1]
changed: [web2]

PLAY RECAP *********************************************************************
web1                       : ok=8    changed=7    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
web2                       : ok=8    changed=7    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

Funciona y `curl -sI http://127.0.0.1:8081/` contesta `200 OK`. Ahora lo que hizo alguien en el escenario, lanzarlo otra vez:

```bash
ansible-playbook heredado/playbook-ingenuo.yml
```

```
...
TASK [Sitio de la tienda] ******************************************************
changed: [web1]
changed: [web2]

TASK [Activar el sitio] ********************************************************
[ERROR]: Task failed: Module failed: The command exited with a non-zero return code.
...
fatal: [web1]: FAILED! => {"changed": true, "cmd": "ln -s /etc/nginx/sites-available/tienda /etc/nginx/sites-enabled/tienda", ... "stderr": "ln: failed to create symbolic link '/etc/nginx/sites-enabled/tienda': File exists", ...}
fatal: [web2]: FAILED! => ...

PLAY RECAP *********************************************************************
web1                       : ok=5    changed=4    unreachable=0    failed=1    skipped=0    rescued=0    ignored=0
web2                       : ok=5    changed=4    unreachable=0    failed=1    skipped=0    rescued=0    ignored=0
```

`ln -s` falla porque el enlace ya existe, y el playbook se para. Pero lo peor no es el error, es lo que ha pasado sin error en la tarea anterior:

```bash
ansible web1 -b -a "grep -n server_tokens /etc/nginx/nginx.conf"
ansible web1 -b -a "nginx -t"
```

```
web1 | CHANGED | rc=0 >>
13:        server_tokens off;
14:        server_tokens off;
23:	# server_tokens off;
...
web1 | FAILED | rc=1 >>
2026/12/26 14:31:54 [emerg] 499#499: "server_tokens" directive is duplicate in /etc/nginx/nginx.conf:14
nginx: configuration file /etc/nginx/nginx.conf test failed
```

El `sed ... /a` añade una línea cada vez que se ejecuta. nginx sigue contestando porque el proceso que está en marcha cargó la configuración antigua, y el script de arranque de Ubuntu prueba la configuración antes de reiniciar y aborta. El problema llega el día que nginx tiene que arrancar desde cero, que suele ser después de un reinicio y a mala hora:

```bash
ansible web1 -b -m ansible.builtin.shell -a "service nginx stop; service nginx start"
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8081/
```

```
web1 | FAILED | rc=1 >>
 * Stopping nginx nginx
   ...done.
 * Starting nginx nginx
   ...fail!
000
```

Es exactamente lo que cuenta el escenario. Pasar el script a Ansible no lo ha arreglado: Ansible no hace idempotente lo que no lo es, solo ejecuta.

### 4. Lo que dice ansible-lint

```bash
ansible-lint heredado/playbook-ingenuo.yml
```

```
WARNING  Listing 13 violation(s) that are fatal
command-instead-of-module: apt-get used in place of apt-get module
heredado/playbook-ingenuo.yml:13 Task/Handler: Instalar nginx

no-changed-when: Commands should not change things if nothing needs doing.
heredado/playbook-ingenuo.yml:13 Task/Handler: Instalar nginx

command-instead-of-module: sed used in place of template, replace or lineinfile module
heredado/playbook-ingenuo.yml:16 Task/Handler: Ocultar la versión de nginx
...
# Rule Violation Summary

  3 command-instead-of-module profile:basic tags:command-shell,idiom
  3 command-instead-of-shell profile:basic tags:command-shell,idiom
  7 no-changed-when profile:basic tags:command-shell,idempotency

Failed: 13 failure(s), 0 warning(s) in 1 files processed of 1 encountered. Last profile that met the validation criteria was 'min'.
```

(En la máquina de pruebas salían antes unos avisos de deprecación de los callbacks `oneline` y `tree`, que no tienen que ver con el lab.)

Las tres reglas resumen el problema:

- `command-instead-of-module`: hay un módulo que hace eso (`apt`, `lineinfile`, `service`). Los módulos comparan el estado actual con el que pides y solo actúan si hace falta.
- `no-changed-when`: una tarea `shell` o `command` siempre dice `changed`. Si de verdad necesitas una, tienes que decirle a Ansible cuándo ha cambiado algo (`changed_when`) o cuándo no hace falta ejecutarla (`creates`, `removes`).
- `command-instead-of-shell`: `shell` pasa por `/bin/sh`, con todo lo que eso implica (comodines, variables, inyección si metes variables de Ansible). Si no usas tuberías ni redirecciones, `command` es más seguro.

### 5. Rehacer los servidores y leer el rol

Se podría arreglar `nginx.conf` a mano, pero tienes Ansible: los servidores se tiran y se rehacen.

```bash
./scripts/limpiar.sh
./scripts/preparar_entorno.sh
```

Mientras, abre `roles/web/`. Un rol es una carpeta con nombres fijos que Ansible conoce:

```
roles/web/
├── defaults/main.yml     valores por defecto de las variables
├── handlers/main.yml     acciones que se disparan si algo cambia
├── meta/main.yml         descripción y dependencias
├── tasks/main.yml        las tareas
└── templates/            plantillas Jinja2 (*.j2)
```

En `tasks/main.yml` ninguna tarea dice "haz esto", todas dicen "esto tiene que estar así":

- `apt` con `state: present`: nginx instalado. Si ya lo está, no hace nada. `cache_valid_time: 3600` evita un `apt-get update` en cada pasada.
- `lineinfile` con `regexp: '^\s*#?\s*server_tokens'`: busca la línea, esté comentada o no, y la deja como `server_tokens off;`. Si no la encuentra, la añade después de `http {`. Nunca deja dos.
- `template`: genera el fichero desde la plantilla, lo compara con el del servidor y solo lo sustituye si es distinto. Esto sustituye al `cat > fichero <<FIN`.
- `file` con `state: link` y `state: absent`: el enlace existe, el sitio por defecto no existe. Lanzado dos veces, no falla.
- `command: nginx -t` con `changed_when: false`: la comprobación de la configuración no cambia nada, así que se lo decimos. Si falla, el rol se para antes de recargar nginx.
- `service` con `state: started` y `enabled: true`: en marcha y activado al arrancar.

Las tareas que cambian configuración llevan `notify: Recargar nginx`. Ese handler está en `handlers/main.yml` y solo se ejecuta si alguna de esas tareas ha cambiado algo, y una sola vez aunque lo avisen cinco. Es la diferencia con el `service nginx restart` del script, que reiniciaba siempre.

`site.yml` aplica el rol al grupo `web` con `serial: 1`, que se explica en el paso 11, y termina comprobando con el módulo `uri` que la portada responde y lleva el nombre del servidor.

### 6. Variables: de dónde sale cada valor

```bash
ansible-inventory --host web2
```

```
{
    "ansible_host": "127.0.0.1",
    "ansible_port": 2222,
    "ansible_ssh_private_key_file": "entorno/claves/id_lab",
    "ansible_user": "admin",
    "web_api_backend": "10.0.0.20:8080",
    "web_api_key": "{{ vault_web_api_key }}",
    "web_client_max_body_size": "20m",
    "web_puerto_publicado": 8082,
    "web_titulo": "Tienda online (entorno de pruebas)",
    "web_worker_connections": 2048
}
```

Esto es lo que el inventario sabe de `web2`: lo de `hosts.yml`, lo de `group_vars/web/` (todos los ficheros de esa carpeta) y lo de `host_vars/web2.yml`. Ahora pregunta lo mismo a los dos:

```bash
ansible web -m ansible.builtin.debug -a var=web_client_max_body_size
```

```
web1 | SUCCESS => {
    "web_client_max_body_size": "<< error 1 - 'web_client_max_body_size' is undefined >>"
}
web2 | SUCCESS => {
    "web_client_max_body_size": "20m"
}
```

`web1` no tiene valor porque el suyo, `10m`, está en `roles/web/defaults/main.yml`, y los defaults de un rol solo existen cuando se ejecuta el rol. Es el nivel de prioridad más bajo: lo pisa cualquier `group_vars`, `host_vars` o `-e`. Por eso los defaults son el sitio para "lo normal", y `host_vars` para la excepción. Así la excepción de `web2` queda escrita, con un comentario que dice por qué, en vez de vivir solo en el disco del servidor.

Ojo con `-e` (extra vars): tiene la prioridad más alta de todas y pisa también `host_vars`. Se ve en el paso 11.

### 7. La clave de la API, cifrada con Vault

`group_vars/web/vars.yml` dice `web_api_key: "{{ vault_web_api_key }}"`, pero `vault_web_api_key` aún no existe:

```bash
ansible web1 -m ansible.builtin.debug -a var=web_api_key
```

```
web1 | SUCCESS => {
    "web_api_key": "<< error 1 - 'vault_web_api_key' is undefined >>"
}
```

Se crea el fichero de secretos y se cifra:

```bash
openssl rand -base64 24 > .vault_pass
chmod 600 .vault_pass
cp inventario/vault.ejemplo.yml inventario/group_vars/web/vault.yml
nano inventario/group_vars/web/vault.yml        # cambia el valor de ejemplo
ansible-vault encrypt --vault-password-file .vault_pass inventario/group_vars/web/vault.yml
head -3 inventario/group_vars/web/vault.yml
```

```
$ANSIBLE_VAULT;1.1;AES256
30613663363330373761343930643036333735646366663334363462613961363162393933313965
3931656161323635323134623764393337386663663063330a373831323633656661323663303939
```

`.vault_pass` es la contraseña de Vault, generada al azar. Está en `.gitignore` y no debe salir de tu máquina; en un equipo se guarda en un gestor de contraseñas y en CI se mete como secreto del pipeline. `vault.yml`, en cambio, sí puede ir al repositorio: cifrado con AES-256 no sirve de nada sin la contraseña.

La convención de prefijar con `vault_` y referenciar desde `vars.yml` tiene una ventaja práctica: un `grep -r web_api_key` te dice de dónde sale la variable sin tener que descifrar nada.

Para no escribir `--vault-password-file` en cada comando, se activa la línea que está comentada en `ansible.cfg`:

```bash
sed -i 's/^# vault_password_file/vault_password_file/' ansible.cfg
ansible-vault view inventario/group_vars/web/vault.yml
ansible web1 -m ansible.builtin.debug -a var=web_api_key
```

```
---
# Plantilla del fichero de secretos. Cópiala a group_vars/web/vault.yml,
# cambia el valor y cífrala con ansible-vault (paso 7 del README).
# Este valor es de ejemplo y no sirve para nada.
vault_web_api_key: "CLAVE-DE-EJEMPLO-NO-REAL-0002"
web1 | SUCCESS => {
    "web_api_key": "$REDACTED$"
}
```

Empezaba comentada porque, si `vault_password_file` apunta a un fichero que no existe, Ansible falla en cualquier comando, use secretos o no. Para cambiar un secreto más adelante: `ansible-vault edit inventario/group_vars/web/vault.yml`.

### 8. Primera pasada del rol

```bash
ansible-playbook site.yml
```

```
PLAY [Servidores web de la tienda] *********************************************

TASK [Gathering Facts] *********************************************************
ok: [web1]

TASK [web : Comprobar que hay clave para la API] *******************************
ok: [web1]

TASK [web : Instalar nginx] ****************************************************
changed: [web1]

TASK [web : Ocultar la versión de nginx en cabeceras y páginas de error] *******
[WARNING]: Module remote_tmp /root/.ansible/tmp did not exist and was created with a mode of 0700, ...
changed: [web1]

TASK [web : Ajustar conexiones por worker] *************************************
ok: [web1]
...
TASK [web : Comprobar la configuración de nginx] *******************************
ok: [web1]

TASK [web : Arrancar nginx y dejarlo activado al inicio] ***********************
changed: [web1]

RUNNING HANDLER [web : Recargar nginx] *****************************************
changed: [web1]

TASK [Comprobar que la web responde en el propio servidor] *********************
ok: [web1]

PLAY [Servidores web de la tienda] *********************************************

TASK [Gathering Facts] *********************************************************
ok: [web2]
...
TASK [web : Ajustar conexiones por worker] *************************************
changed: [web2]
...
PLAY RECAP *********************************************************************
web1                       : ok=15   changed=10   unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
web2                       : ok=15   changed=11   unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

Cosas que mirar en esta salida:

- El play aparece dos veces. Es `serial: 1`: primero hace `web1` entero, handler y comprobación incluidos, y después `web2`.
- `Ajustar conexiones por worker` sale `ok` en `web1` y `changed` en `web2`. En `web1` vale 768, que es justo lo que trae Ubuntu, así que no hay nada que cambiar. En `web2` vale 2048 por su `host_vars`. Esa es la diferencia de un `changed`.
- El handler se ejecuta al final del rol, una vez, aunque lo hayan avisado seis tareas.
- El aviso de `remote_tmp` sale solo la primera vez que se usa sudo en un servidor recién creado. Es informativo.

Desde tu máquina:

```bash
curl -si http://127.0.0.1:8082/
```

```
HTTP/1.1 200 OK
Server: nginx
...
X-Servidor: web2
Accept-Ranges: bytes

<!doctype html>
<!-- Ansible managed -->
<html lang="es">
<head><meta charset="utf-8"><title>Tienda online (entorno de pruebas)</title></head>
<body>
<h1>Tienda online (entorno de pruebas)</h1>
<p>Servido por web2.</p>
</body>
</html>
```

`Server: nginx` sin número de versión es el `server_tokens off`. El comentario `Ansible managed` lo pone la plantilla con `{{ ansible_managed }}`: avisa a quien abra el fichero de que los cambios a mano se van a perder.

### 9. Segunda pasada: idempotencia

```bash
ansible-playbook site.yml
```

```
...
PLAY RECAP *********************************************************************
web1                       : ok=14   changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
web2                       : ok=14   changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

`changed=0` en los dos. Ninguna tarea ha encontrado nada distinto de lo que pide, así que el handler no se ha avisado y nginx no se ha recargado (por eso `ok=14` y no 15). Esto es idempotencia: aplicar lo mismo una o diez veces deja el sistema igual. Y tiene una consecuencia práctica muy útil: si una segunda pasada da `changed` distinto de cero, o el rol tiene un fallo, o alguien ha tocado el servidor.

`comprobar.sh` revisa lo mismo y alguna cosa más:

```bash
./scripts/comprobar.sh
```

```
OK   web1 responde en /salud
OK   web1 se identifica en X-Servidor
OK   web1 no enseña la versión de nginx
OK   web2 responde en /salud
OK   web2 se identifica en X-Servidor
OK   web2 no enseña la versión de nginx
OK   una sola directiva server_tokens en cada servidor
OK   la clave de la API tiene permisos 600
OK   site.yml no tiene cambios pendientes en ningún servidor

fallos: 0
```

La última comprobación lanza `site.yml --check` y lee el resumen. Sale con código 1 si algo falla, así que sirve igual en un cron o en un pipeline.

### 10. Cambios a mano: detectar la deriva

Se reproduce lo de `web2`: alguien sube el límite de subida a mano y, ya puestos, cambia la clave.

```bash
docker exec web2 sed -i 's/client_max_body_size 20m/client_max_body_size 200m/' /etc/nginx/sites-available/tienda
docker exec web2 sh -c 'echo "proxy_set_header X-Api-Key \"OTRA-CLAVE-DE-EJEMPLO\";" > /etc/nginx/snippets/tienda-api.conf'
```

Para ver qué haría Ansible sin que haga nada:

```bash
ansible-playbook site.yml --check --diff --limit web2
```

```
...
TASK [web : Fragmento con la clave de la API] **********************************
changed: [web2]

TASK [web : Sitio de la tienda] ************************************************
--- before: /etc/nginx/sites-available/tienda
+++ after: /root/.ansible/tmp/ansible-local-17974vmm49lan/tmp9g3qzeek/tienda.conf.j2
@@ -7,7 +7,7 @@
 
     root /var/www/tienda;
     index index.html;
-    client_max_body_size 200m;
+    client_max_body_size 20m;
 
     # Para saber qué servidor ha contestado cuando hay balanceador delante.
     add_header X-Servidor web2 always;

changed: [web2]
...
TASK [web : Comprobar la configuración de nginx] *******************************
skipping: [web2]
...
RUNNING HANDLER [web : Recargar nginx] *****************************************
changed: [web2]

TASK [Comprobar que la web responde en el propio servidor] *********************
skipping: [web2]

PLAY RECAP *********************************************************************
web2                       : ok=13   changed=3    unreachable=0    failed=0    skipped=2    rescued=0    ignored=0
```

`--check` es el modo simulación: cada módulo dice qué cambiaría, pero no cambia nada. `--diff` enseña la diferencia línea a línea. `--limit web2` restringe la ejecución a ese servidor aunque el play diga `hosts: web`.

Se ve el `200m` que alguien puso. En cambio, del fragmento con la clave solo se sabe que ha cambiado, sin diff: es el `diff: false` de esa tarea. Sin él, `--diff` habría impreso la clave buena y la mala en la terminal, y de ahí al log del pipeline. Por la misma razón lleva `no_log: true`, que oculta los argumentos y el resultado de la tarea incluso con `-vvv`.

Dos tareas salen `skipping`: `command` y `uri` no saben simular, así que en `--check` no se ejecutan. Tenlo presente, porque en modo check no se está comprobando la sintaxis de nginx.

Para corregirlo, la misma orden sin `--check`:

```bash
ansible-playbook site.yml --limit web2
```

```
...
PLAY RECAP *********************************************************************
web2                       : ok=15   changed=3    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

Si el cambio a mano era necesario, el arreglo es el contrario: llevarlo a `host_vars/web2.yml` y pasar el rol.

### 11. Un despliegue que sale mal, de uno en uno

Alguien quiere subir el límite a 10 megas para todos y lo escribe como lo diría en voz alta:

```bash
ansible-playbook site.yml -e web_client_max_body_size=10mb
```

```
...
TASK [web : Sitio de la tienda] ************************************************
changed: [web1]
...
TASK [web : Comprobar la configuración de nginx] *******************************
[ERROR]: Task failed: Module failed: The command exited with a non-zero return code.
...
fatal: [web1]: FAILED! => {"changed": false, ... "stderr": "2026/12/26 14:33:48 [emerg] 1018#1018: \"client_max_body_size\" directive invalid value in /etc/nginx/sites-enabled/tienda:10\nnginx: configuration file /etc/nginx/nginx.conf test failed", ...}

NO MORE HOSTS LEFT *************************************************************

NO MORE HOSTS LEFT *************************************************************

PLAY RECAP *********************************************************************
web1                       : ok=11   changed=1    unreachable=0    failed=1    skipped=0    rescued=0    ignored=0
```

nginx entiende `10m`, no `10mb`. Lo que importa es todo lo que no ha pasado:

```bash
curl -s http://127.0.0.1:8081/salud
curl -s http://127.0.0.1:8082/salud
ansible web -b -a "grep client_max_body_size /etc/nginx/sites-available/tienda"
```

```
ok
ok
web1 | CHANGED | rc=0 >>
    client_max_body_size 10mb;
web2 | CHANGED | rc=0 >>
    client_max_body_size 20m;
```

- `nginx -t` ha fallado antes del handler, así que nginx no se ha recargado con la configuración rota y `web1` sigue sirviendo con la anterior.
- `serial: 1` con `max_fail_percentage: 0` ha parado el despliegue en el primer fallo. `web2` ni se ha tocado. En el `PLAY RECAP` ni aparece.
- Ojo, `web1` no está bien del todo: el fichero en disco está roto y, si nginx se reinicia ahora, no arranca. Hay que corregir y volver a pasar el rol cuanto antes.

Y fíjate en que, de haber llegado a `web2`, el `-e` habría pisado también su `20m` de `host_vars`. Las extra vars tienen la máxima prioridad.

Para arreglarlo basta con volver a lanzar el rol sin el `-e`:

```bash
ansible-playbook site.yml
```

```
...
PLAY RECAP *********************************************************************
web1                       : ok=15   changed=2    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
web2                       : ok=14   changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

En `web1`, dos cambios: la plantilla vuelve a su valor y el handler recarga. En `web2`, nada.

Para terminar, el rol y el playbook pasan ansible-lint con el perfil más estricto:

```bash
ansible-lint site.yml roles/
```

```
Passed: 0 failure(s), 0 warning(s) in 9 files processed of 10 encountered. Last profile that met the validation criteria was 'production'.
```

## Retos

1. Haz que un fallo de `nginx -t` deje el servidor como estaba. Pista: `block` y `rescue`, y la opción `backup: true` del módulo `template`, que devuelve la ruta de la copia en `backup_file`.
2. Valida `client_max_body_size` antes de tocar nada, con un `assert` que compruebe que encaja con `^[0-9]+[kKmMgG]?$`. Con eso el paso 11 falla sin escribir ningún fichero.
3. Añade etiquetas (`tags: [paquetes]`, `tags: [config]`) a las tareas y lanza solo la parte de configuración con `--tags config`. ¿Qué pasa con el handler?
4. Añade un tercer contenedor con HAProxy delante de `web1` y `web2`, con su propio rol, y usa `delegate_to` para sacar cada servidor del balanceador mientras se actualiza.
5. Monta un workflow de GitHub Actions (en una carpeta del lab, no en `.github/workflows`) que pase `ansible-lint` y `yamllint` en cada push.
6. Prueba el rol con Molecule y su driver de Docker: crea, converge, comprueba la idempotencia y destruye.

## Problemas típicos

| Síntoma | Causa probable |
|---|---|
| `Permission denied (publickey)` | `.ssh` o `authorized_keys` con permisos abiertos en el servidor, o lanzas Ansible desde otra carpeta y no encuentra `entorno/claves/id_lab`. Con `ssh -i entorno/claves/id_lab -p 2221 admin@127.0.0.1 -o UserKnownHostsFile=known_hosts` lo ves más claro. |
| `REMOTE HOST IDENTIFICATION HAS CHANGED` | Has rehecho los contenedores sin `preparar_entorno.sh`, que es el que regenera `known_hosts`. |
| `The vault password file ... was not found` | Has activado `vault_password_file` en `ansible.cfg` y no existe `.vault_pass`. |
| `Decryption failed (no vault secrets were found that could decrypt)` | `.vault_pass` no es la contraseña con la que se cifró `vault.yml`. |
| `'vault_web_api_key' is undefined` | Falta `group_vars/web/vault.yml` o lo has dejado en otra carpeta. |
| `Ansible is being run in a world writable directory ... ignoring it as an ansible.cfg source` | La carpeta tiene permisos 777 (pasa en algunas carpetas compartidas de WSL o VirtualBox). Ansible ignora el `ansible.cfg` y no encuentra el inventario. `chmod o-w .` |
| Tras `docker restart web1` la web no contesta | Los contenedores no tienen systemd y nadie arranca nginx. El rol lo arregla: la tarea `Arrancar nginx` sale `changed`. En una VM real no pasa. |
| `apt` falla con `Failed to update apt cache` | Los contenedores no tienen salida a Internet (proxy, DNS de Docker). |

## Limpiar

```bash
./scripts/limpiar.sh          # contenedores e imagen
./scripts/limpiar.sh --todo   # además la clave SSH del lab, known_hosts y .vault_pass
```

`limpiar.sh` no toca `inventario/group_vars/web/vault.yml`. Si quieres dejar la carpeta como la descargaste, bórralo a mano y vuelve a comentar la línea `vault_password_file` de `ansible.cfg`. Sin `.vault_pass` ese fichero ya no se puede descifrar.
