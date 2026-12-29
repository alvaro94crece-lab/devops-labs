# DevSecOps: secretos, SAST, dependencias y Dockerfile en el pipeline

Un cliente grande pide a la tienda que demuestre que revisa la seguridad de su código antes de desplegarlo. En este lab se pasa la API de pedidos por cinco análisis automáticos (secretos en el código y en el historial, análisis estático con bandit, reglas propias con semgrep, dependencias vulnerables con pip-audit y el Dockerfile con checkov), se corrige lo que sale y se deja todo en un script y un workflow que bloquean el siguiente fallo antes de que llegue a main.

Nivel: intermedio. Hace falta manejarse con Git y la terminal y leer algo de Python. No hace falta Docker ni cuenta en ningún sitio: todo se hace en local con herramientas que se instalan con pip.

## El escenario

La API de pedidos de la tienda ficticia de los labs anteriores es un Flask pequeño que lleva un año en producción. El cuestionario de seguridad del cliente pregunta, entre otras cosas, si el repositorio contiene credenciales, si se analizan las dependencias y si hay controles automáticos en el pipeline. Nadie sabe qué contestar. Lo único que se sabe:

- en junio, Lucía quitó unas claves de AWS de `config.py` "porque no debían estar ahí";
- `config.py` lleva la cadena de conexión a la base de datos "por si falta la variable";
- el `requirements.txt` no se toca desde que se escribió;
- el Dockerfile lo hizo alguien con prisa.

Preguntas (respuestas en [SOLUCION.md](SOLUCION.md)):

1. Las claves de AWS se quitaron de `config.py` en junio. ¿Siguen expuestas? ¿Qué se hace primero, reescribir el historial o rotarlas?
2. bandit no encuentra la contraseña de la base de datos, y detect-secrets no encuentra la inyección SQL. ¿Por qué? ¿Qué dice eso sobre fiarse de una sola herramienta?
3. El hook `pre-commit` bloquea los secretos. ¿Por qué hace falta repetir el análisis en CI?
4. bandit marca `import subprocess` (B404). ¿Es un fallo? ¿Cuándo está justificado un `# nosec`?
5. pip-audit dice que `boto3==1.26.0` no tiene vulnerabilidades. ¿Quiere decir que esa línea del `requirements.txt` no aporta riesgo?

## Requisitos

- Linux, macOS o WSL2 con Python 3.11 o posterior, `git` y `pipx` (o ganas de crear un segundo entorno virtual).
- Conexión a PyPI para instalar las herramientas y para que pip-audit consulte las vulnerabilidades.
- Nada más. Ni Docker ni cuenta de AWS: las claves que aparecen son las de ejemplo de la documentación de AWS y no funcionan en ningún sitio.

Sobre las salidas: son de ejecuciones reales con Python 3.13, bandit 1.9.4, detect-secrets 1.5.0, semgrep 1.190.0, pip-audit 2.10.1, checkov 3.4.20 y git-filter-repo 2.47.0, recortadas donde pone `...`. Los hashes de los tres commits que crea `preparar_repo.sh` salen iguales en cualquier máquina porque llevan fecha y autor fijos; los de los commits que hagas tú durante el lab serán otros. pip-audit consulta la base de datos de vulnerabilidades en el momento, así que el número de vulnerabilidades que te salga puede ser mayor.

## Qué hay en la carpeta

| Fichero | Para qué |
|---|---|
| `app-pedidos/` | La API tal como está: `app.py`, `config.py`, `requirements.txt` y `Dockerfile`, con sus fallos. |
| `corregido/` | Las versiones corregidas, cada cambio comentado con el hallazgo que lo motiva. Incluye `requirements.in` (dependencias directas) y `requirements.txt` (todo fijado). |
| `herramientas.txt` | Versiones fijas de las herramientas del lab (menos checkov, que va aparte). |
| `scripts/preparar_repo.sh` | Crea `trabajo/app-pedidos`, un repositorio con tres commits y unas claves en el historial. |
| `scripts/buscar_secretos_historial.sh` | Pasa detect-secrets por todos los commits y dice en cuáles está cada secreto. |
| `scripts/analizar.sh` | Los cinco análisis seguidos, con resumen y código de salida para CI. |
| `scripts/probar_api.py` | Prueba la API con el cliente de pruebas de Flask: que funciona y que los ataques no pasan. |
| `scripts/limpiar.sh` | Borra lo generado. |
| `hooks/pre-commit` | Hook de Git que no deja hacer un commit con un secreto nuevo. |
| `reemplazos-historial.txt` | Reglas para limpiar el historial con `git filter-repo`. |
| `reglas-semgrep/tienda.yml`, `tienda.py` | Dos reglas propias de semgrep y sus casos de prueba. |
| `ejemplo-workflow/seguridad.yml` | Workflow de GitHub Actions que lanza `analizar.sh` en cada push y cada PR. |

## Pasos

Todos los comandos se lanzan desde la carpeta del lab salvo que se diga otra cosa.

### 1. Instalar las herramientas y crear el repositorio de trabajo

```bash
python3 -m venv .venv
. .venv/bin/activate
pip install -r herramientas.txt
pipx install checkov==3.4.20
./scripts/preparar_repo.sh
```

```
repositorio creado en trabajo/app-pedidos
2f4ffe7 Quitar claves de AWS de config.py
fbbca86 Dockerfile para desplegar en el servidor nuevo
9828e33 Primera versión de la API de pedidos
```

Las versiones van fijas en `herramientas.txt` por lo mismo que se fijan las dependencias de una aplicación: si el pipeline instala "la última", un día aparece una regla nueva, el pipeline se pone en rojo y nadie ha tocado el código. Subir de versión tiene que ser un cambio que se ve en un commit.

Ojo con checkov: depende de `bc-detect-secrets`, una copia modificada de detect-secrets que se instala en el mismo módulo de Python (`detect_secrets`) y pisa al original. Con los dos en el mismo entorno, el comando `detect-secrets` pasa a comportarse distinto (por ejemplo, ignora cualquier URL con credenciales si el dominio es `example.com`). Por eso checkov va con `pipx`, que le da un entorno propio. Si no tienes pipx, crea otro entorno virtual solo para él.

`preparar_repo.sh` crea `trabajo/app-pedidos` con tres commits de dos personas ficticias. En el primero, `config.py` lleva las claves de AWS escritas; en el tercero se cambian por `os.environ.get`. Es lo que pasa en la vida real: el fichero actual parece limpio.

### 2. La foto completa antes de tocar nada

```bash
git clone -q trabajo/app-pedidos /tmp/app-pedidos-inicial
./scripts/analizar.sh /tmp/app-pedidos-inicial
```

```
===== secretos: secretos
no hay .secrets.baseline

===== sast: bandit -q -r . -x ./tests --severity-level medium
...
===== resumen
secretos      FALLA
sast          FALLA
reglas        FALLA
dependencias  FALLA
dockerfile    FALLA
5 análisis con fallos
```

Se lanza sobre un clon para no ensuciar el repositorio de trabajo. `analizar.sh` ejecuta los cinco análisis aunque falle alguno, porque lo que interesa la primera vez es el tamaño del problema, y sale con código 1 al final. El resto del lab va análisis por análisis, que es como se entiende lo que dice cada herramienta. En un proyecto real que se analiza por primera vez es normal que salga todo en rojo; lo que no tiene sentido es activar el bloqueo en CI ese mismo día sin haber limpiado antes.

### 3. Secretos en el código actual

```bash
cd trabajo/app-pedidos
detect-secrets scan --no-verify | python3 -m json.tool | sed -n '/"results"/,/generated_at/p'
```

```
    "results": {
        "config.py": [
            {
                "type": "Basic Auth Credentials",
                "filename": "config.py",
                "hashed_secret": "b5d5fdb85d912e74b5146d212dd73a62e70419d8",
                "is_verified": false,
                "line_number": 9
            }
        ]
    },
    "generated_at": "2026-12-29T14:36:23Z"
```

detect-secrets recorre los ficheros versionados con una lista de detectores: expresiones regulares para formatos conocidos (claves de AWS, tokens de GitHub, de Slack...), palabras clave (`password = "..."`) y cadenas con mucha entropía, que es como se pillan las claves que no tienen un formato reconocible. Aquí encuentra `usuario:contraseña@` dentro de la URL de la base de datos: la contraseña de producción, escrita como valor por defecto.

El resultado no guarda el secreto, sino su SHA-1 (`hashed_secret`). Así el informe se puede guardar o subir al repositorio sin repetir la fuga.

`--no-verify` es importante. Sin él, detect-secrets intenta comprobar si algunos secretos son válidos, y en el caso de AWS eso significa mandar la clave a `sts.amazonaws.com`. Con un secreto de verdad puede ser lo que quieres, pero que una herramienta de análisis envíe credenciales a un tercero sin que lo hayas pedido no es buena costumbre. trufflehog hace lo mismo por defecto.

Las claves de AWS no salen porque en este commit ya no están en el fichero.

### 4. Secretos en el historial

Primero a mano, que es lo que haría cualquiera que clone el repositorio:

```bash
git log -S AKIAIOSFODNN7EXAMPLE --oneline
git log -G 'AKIA[0-9A-Z]{16}' -p --format='%h %s' -- config.py | grep -E '^[0-9a-f]{7} |^[-+].*AKIA'
cd ../..
```

```
2f4ffe7 Quitar claves de AWS de config.py
9828e33 Primera versión de la API de pedidos
2f4ffe7 Quitar claves de AWS de config.py
-AWS_ACCESS_KEY_ID = "AKIAIOSFODNN7EXAMPLE"
9828e33 Primera versión de la API de pedidos
+AWS_ACCESS_KEY_ID = "AKIAIOSFODNN7EXAMPLE"
```

`git log -S texto` lista los commits en los que cambia el número de veces que aparece ese texto: el que lo añade y el que lo quita. `-G` hace lo mismo con una expresión regular, que es lo útil cuando no sabes qué clave buscas pero sí su forma (las claves de acceso de AWS empiezan por `AKIA` y tienen 20 caracteres). Con `-p` sale el diff y se ve la línea con `+` y con `-`.

Ahora con el script, que no necesita saber qué buscar:

```bash
./scripts/buscar_secretos_historial.sh trabajo/app-pedidos
```

```
analizando 3 commits de /home/.../trabajo/app-pedidos
secretos distintos en el historial: 3

- Basic Auth Credentials en config.py:9 (sha1 b5d5fdb85d)
    aparece por primera vez: 9828e33 2026-03-02 Lucia Prieto "Primera versión de la API de pedidos"
    presente en los commits: 9828e33 fbbca86 2f4ffe7
    en el último commit: SÍ
- AWS Access Key en config.py:16 (sha1 25910f981e)
    aparece por primera vez: 9828e33 2026-03-02 Lucia Prieto "Primera versión de la API de pedidos"
    presente en los commits: 9828e33 fbbca86
    en el último commit: no (borrado, pero sigue en el historial)
- AWS Access Key en config.py:17 (sha1 d70eab0860)
    aparece por primera vez: 9828e33 2026-03-02 Lucia Prieto "Primera versión de la API de pedidos"
    presente en los commits: 9828e33 fbbca86
    en el último commit: no (borrado, pero sigue en el historial)
```

El script saca cada commit a una carpeta temporal con `git archive`, pasa detect-secrets y cruza los resultados por el hash del secreto. La segunda "AWS Access Key" es en realidad la clave secreta (`AWS_SECRET_ACCESS_KEY`); detect-secrets usa el mismo tipo para las dos.

Esto responde a la primera pregunta del cuestionario: sí, el repositorio contiene credenciales, aunque el fichero actual no las tenga. Cualquier clon de los últimos nueve meses las lleva dentro.

En un repositorio grande, analizar el árbol entero de cada commit es lento. Para eso están gitleaks (`gitleaks git .`) y trufflehog (`trufflehog git file://.`), que leen solo los diffs. El script está para ver la idea con una herramienta que ya tienes instalada.

### 5. Limpiar el historial (en una copia)

Antes de nada: la clave se rota. Se desactiva en IAM y se crea otra, o mejor, se deja de usar claves y la aplicación toma las credenciales del rol de la instancia (como hace `corregido/config.py`). Reescribir el historial no deshace la fuga, solo evita que la clave siga viajando en cada clon nuevo. El orden y el motivo están en la solución de la pregunta 1.

`git filter-repo` exige trabajar sobre un clon recién hecho, para que no destroces tu copia de trabajo por accidente:

```bash
cd trabajo
git clone --no-local app-pedidos app-pedidos-limpio
cd app-pedidos-limpio
cat ../../reemplazos-historial.txt
git filter-repo --replace-text ../../reemplazos-historial.txt
git log --oneline
git show HEAD~2:config.py | sed -n 15,17p
cd ../..
```

```
...
regex:(AWS_ACCESS_KEY_ID = )"AKIA[0-9A-Z]{16}"==>\1""
regex:(AWS_SECRET_ACCESS_KEY = )"[^"]+"==>\1""
NOTICE: Removing 'origin' remote; see 'Why is my origin removed?'
        in the manual if you want to push back there.
...
Parsed 3 commits
New history written in 0.04 seconds; now repacking/cleaning...
...
dd7e58d Quitar claves de AWS de config.py
7bd1504 Dockerfile para desplegar en el servidor nuevo
b7e8162 Primera versión de la API de pedidos
# Las facturas se suben a S3.
AWS_ACCESS_KEY_ID = ""
AWS_SECRET_ACCESS_KEY = ""
```

`--replace-text` aplica las sustituciones a todos los ficheros de todos los commits. Las reglas usan expresiones regulares y no el secreto literal, para no dejarlo escrito otra vez en otro fichero.

Fíjate en dos cosas. Los tres hashes han cambiado: es otro historial, y cualquiera que tenga un clon del antiguo tiene que tirarlo y volver a clonar, porque si hace `git pull` mezcla los dos y la clave vuelve. Y filter-repo ha quitado el remoto `origin` a propósito, para que no hagas `git push --force` sin pensarlo. En un repositorio real eso se coordina con todo el equipo, y en GitHub además hay que contar con que las PR antiguas y las copias en forks siguen teniendo los commits viejos.

```bash
./scripts/buscar_secretos_historial.sh trabajo/app-pedidos-limpio
```

```
analizando 3 commits de /home/.../trabajo/app-pedidos-limpio
secretos distintos en el historial: 1

- Basic Auth Credentials en config.py:9 (sha1 b5d5fdb85d)
    aparece por primera vez: b7e8162 2026-03-02 Lucia Prieto "Primera versión de la API de pedidos"
    presente en los commits: b7e8162 7bd1504 dd7e58d
    en el último commit: SÍ
```

Quedan las claves de AWS fuera; la contraseña de la base de datos sigue porque no estaba en las reglas. El resto del lab sigue en `trabajo/app-pedidos`, el repositorio original.

### 6. Que no vuelva a entrar: baseline y hook pre-commit

Primero se arregla el fichero, y solo después se crea la baseline. Si se crea con la contraseña dentro, la contraseña queda "aceptada" y el hook no volverá a quejarse de ella.

```bash
cd trabajo/app-pedidos
cp ../../corregido/config.py .
detect-secrets scan --no-verify > .secrets.baseline
python3 -c 'import json; print(json.load(open(".secrets.baseline"))["results"])'
cp ../../hooks/pre-commit .git/hooks/pre-commit
chmod +x .git/hooks/pre-commit
printf '.env*\n*.db\n__pycache__/\n' > .gitignore
git add config.py .secrets.baseline .gitignore
git commit -m "Config sin secretos y baseline de detect-secrets"
```

```
{}
[main 9e75ba2] Config sin secretos y baseline de detect-secrets
 3 files changed, 137 insertions(+), 10 deletions(-)
 create mode 100644 .gitignore
 create mode 100644 .secrets.baseline
```

El `config.py` nuevo lee `DATABASE_URL` con `os.environ["DATABASE_URL"]`, sin valor por defecto. Si falta la variable, la API no arranca y el error sale en el primer segundo, que es mucho mejor que arrancar contra la base de datos de producción desde un portátil.

La baseline (`.secrets.baseline`) es la lista de hallazgos ya revisados. Se sube al repositorio. El hook compara cada commit con ella: lo que está en la baseline no bloquea; cualquier cosa nueva, sí. Lo pruebo con un fichero de variables que alguien quiere subir "para no perderlo":

```bash
printf 'DATABASE_URL=postgresql://pedidos:Tienda-2025-nueva@db-pedidos:5432/pedidos\n' > produccion.env
git add produccion.env
git commit -m "Variables de producción"
```

```
ERROR: Potential secrets about to be committed to git repo!

Secret Type: Basic Auth Credentials
Location:    produccion.env:1

Possible mitigations:
  - For information about putting your secrets in a safer place, please ask in
    #security
  - Mark false positives with an inline `pragma: allowlist secret` comment
...
```

El commit no se hace. `.gitignore` tiene `.env*`, pero el fichero se llama `produccion.env` y no encaja: por eso no basta con el `.gitignore`. Se deshace:

```bash
git reset -q produccion.env && rm produccion.env
```

Ahora un falso positivo. Los tests necesitan un usuario de prueba con contraseña:

```bash
mkdir -p tests
printf '# Usuario de pruebas que crea la base de datos de test.\nUSUARIO_PRUEBA = "cliente_test"\nPASSWORD_PRUEBA = "pedidos-test-123"\n' > tests/datos.py
git add tests && git commit -m "Datos de prueba"
```

```
ERROR: Potential secrets about to be committed to git repo!

Secret Type: Secret Keyword
Location:    tests/datos.py:3
...
```

Hay dos formas de aceptarlo. Una es añadir `# pragma: allowlist secret` al final de la línea, que queda a la vista en la revisión del código. La otra es regenerar la baseline (`detect-secrets scan --no-verify --baseline .secrets.baseline`) y marcar el hallazgo como falso positivo con `detect-secrets audit .secrets.baseline`, que es interactivo. Para una línea suelta prefiero el comentario:

```bash
sed -i 's/^PASSWORD_PRUEBA = "pedidos-test-123"$/& # pragma: allowlist secret/' tests/datos.py
git add tests && git commit -m "Datos de prueba"
```

```
[main fbd3321] Datos de prueba
 1 file changed, 3 insertions(+)
 create mode 100644 tests/datos.py
```

El hook vive en `.git/hooks`, que no se sube al repositorio: cada persona lo tiene que instalar, y `git commit --no-verify` se lo salta. Es una ayuda para no meter la pata, no un control.

### 7. SAST con bandit

```bash
bandit -q -r . -x ./tests -f custom --msg-template '{relpath}:{line} {test_id} {severity}/{confidence} {msg}'
```

```
app.py:8 B404 LOW/HIGH Consider possible security implications associated with the subprocess module.
app.py:28 B608 MEDIUM/MEDIUM Possible SQL injection vector through string-based query construction.
app.py:37 B602 HIGH/HIGH subprocess call with shell=True identified, security issue.
app.py:45 B506 MEDIUM/HIGH Use of unsafe yaml load. Allows instantiation of arbitrary objects. Consider yaml.safe_load().
app.py:55 B501 HIGH/HIGH Call to requests with verify=False disabling SSL certificate checks, security issue.
app.py:52 B113 MEDIUM/LOW Call to requests without timeout
app.py:61 B324 HIGH/HIGH Use of weak MD5 hash for security. Consider usedforsecurity=False
app.py:65 B201 HIGH/MEDIUM A Flask app appears to be run with debug=True, which exposes the Werkzeug debugger and allows the execution of arbitrary code.
app.py:65 B104 MEDIUM/MEDIUM Possible binding to all interfaces.
```

bandit convierte cada fichero de Python en su árbol sintáctico y le pasa una batería de comprobaciones. No ejecuta nada. El formato `custom` deja una línea por hallazgo; sin `-f` sale el informe largo, con el trozo de código y un enlace a la explicación de cada regla.

Cada hallazgo lleva dos valoraciones. La severidad es lo grave que sería si fuese real, y la confianza es lo seguro que está bandit de que lo es. B113 (petición sin timeout) tiene confianza baja porque bandit no sabe si hay un timeout por defecto configurado en otro sitio. B602 (`shell=True` con texto que viene de fuera) tiene las dos altas, y con razón.

Para comprobar que no son teoría, la versión del tercer commit se puede sacar a otra carpeta con un worktree y probar con el cliente de pruebas de Flask. Hace falta un entorno con las dependencias de la API; uso ya las versiones corregidas de `corregido/requirements.txt` para no tener dos entornos:

```bash
python3 -m venv ../../.venv-api
../../.venv-api/bin/pip install -q -r ../../corregido/requirements.txt
git worktree add ../version-heredada 2f4ffe7
cd ../..
.venv-api/bin/python scripts/probar_api.py trabajo/version-heredada
```

```
OK    pedidos de ana: [[1, 30.5, 'enviado']]
FALLA cliente=x' OR '1'='1 (inyección SQL): [[1, 30.5, 'enviado'], [2, 12.0, 'pendiente']]
/bin/sh: 1: ./generar_informe.sh: not found
FALLA mes=2026-12;id (inyección de comandos): 200
FALLA YAML con etiqueta !!python/object: 200
OK    YAML normal: {'productos': 2}
FALLA /salud: b'<!doctype html>\n<html lang=en>\n<title>404 Not Found</title>...'
FALLA hash de contraseña con scrypt: False
```

La inyección SQL devuelve los pedidos de todos los clientes. La de comandos se ve mejor pidiendo el cuerpo de la respuesta: el script del informe no existe, pero el shell sigue con lo que va detrás del `;`:

```bash
cd trabajo/version-heredada
RUTA_SQLITE=/tmp/pedidos.db ../../.venv-api/bin/python -c 'import app; print(app.app.test_client().get("/informe?mes=2026-12;id").data.decode())'
cd ../..
```

```
/bin/sh: 1: ./generar_informe.sh: not found
uid=0(root) gid=0(root) groups=0(root)
```

En la máquina de pruebas salió `root` porque se lanzó como root; a ti te saldrá tu usuario. En el servidor sería el usuario con el que corre la API, que en el Dockerfile heredado es root. Las pruebas solo usan `id` y `os.getcwd`, que no cambian nada.

### 8. Corregir y justificar las excepciones

```bash
cd trabajo/app-pedidos
cp ../../corregido/app.py .
git diff --stat
bandit -r . -x ./tests 2>&1 | sed -n '/Test results/,/Total potential/p'
```

```
 app.py | 69 +++++++++++++++++++++++++++++++++++++++++++++++++-----------------
 1 file changed, 51 insertions(+), 18 deletions(-)
Test results:
	No issues identified.

Code scanned:
	Total lines of code: 66
	Total lines skipped (#nosec): 0
	Total potential issues skipped due to specifically being disabled (e.g., #nosec BXXX): 2
```

Los cambios están comentados en el propio `corregido/app.py`. En resumen: consulta parametrizada con `?` (el valor viaja aparte del SQL y una comilla ya no cierra nada), el mes se valida con una expresión regular y el script se lanza con la orden en lista y sin shell, `yaml.safe_load` en vez de `yaml.Loader`, validación de certificado y timeout en la llamada a la mensajería, contraseñas con scrypt (`werkzeug.security`) en vez de MD5, y el servidor de desarrollo solo en 127.0.0.1 y sin depurador.

Quedan dos hallazgos que no son fallos: `import subprocess` (B404) y la llamada a `subprocess.run` (B603), que bandit marca siempre aunque no haya shell. Se aceptan con `# nosec B404` y `# nosec B603`, con el código de la regla. Un `# nosec` sin código silencia todas las reglas de esa línea, incluida la que alguien añada mañana. Y la justificación va en un comentario aparte, en la línea de encima: bandit interpreta como códigos de regla las palabras que vienen detrás de `nosec` y se queja si encuentra algo que no lo es.

La línea final del informe cuenta los dos `nosec`. Conviene vigilar ese número: si sube en cada PR, alguien está apagando avisos en vez de arreglarlos.

```bash
cd ../..
.venv-api/bin/python scripts/probar_api.py trabajo/app-pedidos
```

```
OK    pedidos de ana: [[1, 30.5, 'enviado']]
OK    cliente=x' OR '1'='1 (inyección SQL): []
OK    mes=2026-12;id (inyección de comandos): 400
OK    YAML con etiqueta !!python/object: 400
OK    YAML normal: {'productos': 2}
OK    /salud: b'ok'
OK    hash de contraseña con scrypt: True
```

La API sigue funcionando y los ataques ya no pasan. Arreglar un hallazgo de seguridad sin una prueba que lo demuestre es fiarse de que el cambio hace lo que crees.

```bash
cd trabajo/app-pedidos
git add app.py && git commit -q -m "Corregir hallazgos de bandit"
cd ../..
```

### 9. Reglas propias con semgrep

bandit trae sus reglas y ya está. semgrep permite escribir las tuyas con patrones que se parecen al código. `reglas-semgrep/tienda.yml` tiene dos: una caza `os.environ.get("ALGO_SECRETO", "valor")` (lo que tenía `config.py` y bandit no vio) y otra las consultas SQL construidas con f-strings, `+`, `.format()` o `%`.

Una regla sin pruebas se rompe sin que nadie se entere. En `tienda.py` cada caso lleva encima `ruleid:` (tiene que saltar) u `ok:` (no tiene que saltar):

```bash
export SEMGREP_ENABLE_VERSION_CHECK=0 SEMGREP_SEND_METRICS=off
semgrep --test reglas-semgrep/
```

```
...
2/2: ✓ All tests passed
No tests for fixes found.
```

La primera versión de la regla SQL fallaba con `"... '" + cliente + "'"`: el patrón `"..." + $X` no encaja porque Python lo agrupa como `("..." + cliente) + "'"`. El test lo cazó antes de usar la regla de verdad.

Las dos variables de entorno evitan que semgrep consulte su servidor para buscar versiones nuevas y que mande métricas de uso. Con las reglas en local no necesita conexión. Ahora, sobre el código actual y sobre el `config.py` heredado:

```bash
semgrep scan --config reglas-semgrep/tienda.yml --error --quiet trabajo/app-pedidos; echo "código de salida: $?"
semgrep scan --config reglas-semgrep/tienda.yml --error --quiet --no-git-ignore app-pedidos/config.py
```

```
código de salida: 0

┌────────────────┐
│ 1 Code Finding │
└────────────────┘

    app-pedidos/config.py
   ❯❯❱ reglas-semgrep.tienda-secreto-con-valor-por-defecto
          ❰❰ Blocking ❱❱
          "DATABASE_URL" tiene un valor por defecto escrito en el código. Si es un secreto, queda en el
          repositorio y en la imagen. Usa os.environ["DATABASE_URL"] para que la aplicación falle al arrancar
          si falta.

            7┆ DATABASE_URL = os.environ.get(
            8┆     "DATABASE_URL",
            9┆     "postgresql://pedidos:Tienda-2024-pedidos@db-pedidos:5432/pedidos",
           10┆ )
```

`--error` hace que semgrep salga con código 1 si encuentra algo. Sin él sale con 0 siempre y un pipeline nunca se pondría en rojo: es el mismo error que el `|| true` del lab de CI. `--no-git-ignore` hace falta en el segundo comando porque semgrep, dentro de un repositorio de Git, solo analiza lo que está versionado y se salta lo demás sin avisar.

### 10. Dependencias con pip-audit

```bash
cd trabajo/app-pedidos
pip-audit -r requirements.txt --no-deps --disable-pip --progress-spinner off
```

```
WARNING:pip_audit._cli:--no-deps is supported, but users are encouraged to fully hash their pinned dependencies
WARNING:pip_audit._cli:Consider using a tool like `pip-compile`: https://pip-tools.readthedocs.io/en/latest/#using-hashes
Found 61 known vulnerabilities in 6 packages
Name     Version ID              Fix Versions
-------- ------- --------------- -------------
flask    2.2.2   PYSEC-2023-62   2.2.5,2.3.2
flask    2.2.2   PYSEC-2023-62   2.2.5,2.3.2
flask    2.2.2   PYSEC-2026-2151 3.1.3
flask    2.2.2   PYSEC-2026-2151 3.1.3
werkzeug 2.2.2   PYSEC-2023-57   2.2.3
werkzeug 2.2.2   PYSEC-2023-58   2.2.3
...
pyyaml   5.3.1   PYSEC-2021-142  5.4
pyyaml   5.3.1   PYSEC-2021-142  5.4
```

pip-audit compara cada paquete y versión con la base de datos de vulnerabilidades de PyPI. `--no-deps --disable-pip` le dice que no instale nada para resolver dependencias y que se fíe de las versiones fijadas en el fichero, que es más rápido y no ejecuta código de los paquetes. El aviso del principio recuerda que lo ideal es fijar también el hash de cada paquete.

Ojo con el recuento: en esta ejecución cada vulnerabilidad salió dos veces. Con `-f json` y contando identificadores distintos son 33: 11 en Werkzeug, 10 en urllib3, 5 en Jinja2, 4 en requests, 2 en Flask y 1 en PyYAML. Con `--aliases on` sale también el CVE de cada una; por ejemplo, PYSEC-2021-142 es CVE-2020-14343, ejecución de código al cargar YAML con `FullLoader` en PyYAML anterior a 5.4.

boto3 sale limpio, pero mira la quinta pregunta: el fichero heredado solo fija lo que alguien escribió a mano. Las dependencias de boto3 (botocore, s3transfer...) no están, así que con `--no-deps` pip-audit ni las mira.

La forma de arreglarlo es separar lo que pides de lo que instalas. `requirements.in` lista las dependencias directas sin versión; `requirements.txt` se genera instalándolas en un entorno limpio y congelándolo, de modo que fija todo el árbol:

```bash
cp ../../corregido/requirements.in ../../corregido/requirements.txt .
grep -c '==' requirements.txt
pip-audit -r requirements.txt --no-deps --disable-pip --progress-spinner off
```

```
20
WARNING:pip_audit._cli:--no-deps is supported, but users are encouraged to fully hash their pinned dependencies
WARNING:pip_audit._cli:Consider using a tool like `pip-compile`: https://pip-tools.readthedocs.io/en/latest/#using-hashes
No known vulnerabilities found
```

Para regenerarlo tú: `python3 -m venv /tmp/v && /tmp/v/bin/pip install -r requirements.in && /tmp/v/bin/pip freeze`, y añadir la cabecera. `pip-compile` (de pip-tools) o `uv pip compile` hacen lo mismo sin instalar nada y pueden añadir los hashes. Subir de Flask 2.2 a 3.1 o de urllib3 1.26 a 2.x no es gratis: son versiones mayores y hay que pasar los tests. En este lab `probar_api.py` ya se ejecutó con estas versiones en el paso 8.

```bash
git add requirements.in requirements.txt && git commit -q -m "Dependencias actualizadas y fijadas"
```

### 11. El Dockerfile con checkov

```bash
BC_SKIP_MAPPING=TRUE checkov -f Dockerfile --framework dockerfile --compact --quiet
```

```
dockerfile scan results:

Passed checks: 22, Failed checks: 4, Skipped checks: 0

Check: CKV_DOCKER_7: "Ensure the base image uses a non latest version tag"
	FAILED for resource: Dockerfile.FROM
	File: Dockerfile:1-1
Check: CKV_DOCKER_4: "Ensure that COPY is used instead of ADD in Dockerfiles"
	FAILED for resource: Dockerfile.ADD
	File: Dockerfile:2-2
Check: CKV_DOCKER_2: "Ensure that HEALTHCHECK instructions have been added to container images"
	FAILED for resource: Dockerfile.
	File: Dockerfile:1-6
Check: CKV_DOCKER_3: "Ensure that a user for the container has been created"
	FAILED for resource: Dockerfile.
	File: Dockerfile:1-6
```

checkov analiza ficheros de infraestructura como código (Terraform, CloudFormation, Kubernetes, Dockerfile...). `BC_SKIP_MAPPING=TRUE` evita que intente descargar de la nube de Prisma Cloud las guías de cada regla; no hacen falta y sin conexión a ese dominio solo añade errores y espera. `--compact` quita el trozo de código de cada fallo y `--quiet` no lista las comprobaciones que pasan.

Los cuatro fallos son de los que se ven en el lab del Dockerfile: `latest` cambia sin avisar, `ADD` también descarga URLs y descomprime, sin `HEALTHCHECK` nadie sabe si la API responde y sin `USER` el proceso es root. Lo que checkov no dice es igual de interesante: no le importa que `CMD python app.py` esté en forma shell ni que pip deje su caché en la imagen. Un linter específico como hadolint complementa aquí.

```bash
cp ../../corregido/Dockerfile .
BC_SKIP_MAPPING=TRUE checkov -f Dockerfile --framework dockerfile --compact --quiet
git add Dockerfile && git commit -q -m "Dockerfile sin root, con versión fija y healthcheck"
cd ../..
```

```
dockerfile scan results:

Passed checks: 43, Failed checks: 0, Skipped checks: 0
```

Pasa de 26 comprobaciones a 43 porque checkov evalúa también las instrucciones nuevas (`USER`, `HEALTHCHECK`, cada `RUN`).

Esto es análisis del Dockerfile, no de la imagen. Las vulnerabilidades de los paquetes del sistema de `python:3.13-slim` se ven escaneando la imagen construida, con Trivy (`trivy image`) o Grype. Queda como reto porque necesita Docker.

### 12. Todo junto, en local y en CI

```bash
./scripts/analizar.sh trabajo/app-pedidos
```

```

===== secretos: secretos

===== sast: bandit -q -r . -x ./tests --severity-level medium

===== reglas: semgrep scan --config /home/.../reglas-semgrep/tienda.yml --error --quiet --metrics=off .

===== dependencias: pip-audit -r requirements.txt --no-deps --disable-pip --progress-spinner off
WARNING:pip_audit._cli:--no-deps is supported, but users are encouraged to fully hash their pinned dependencies
WARNING:pip_audit._cli:Consider using a tool like `pip-compile`: https://pip-tools.readthedocs.io/en/latest/#using-hashes
No known vulnerabilities found

===== dockerfile: checkov -f Dockerfile --framework dockerfile --compact --quiet
dockerfile scan results:

Passed checks: 43, Failed checks: 0, Skipped checks: 0

===== resumen
secretos      OK
sast          OK
reglas        OK
dependencias  OK
dockerfile    OK
todo en orden
```

En CI, bandit solo bloquea con severidad media o alta (`--severity-level medium`). Bloquear también por las bajas lleva a que la gente añada `nosec` a ciegas para poder hacer merge, que es peor que no tener la regla. Los secretos se comprueban en todos los ficheros versionados, no solo en los del último commit.

`ejemplo-workflow/seguridad.yml` lanza este script en cada push a main y en cada PR. Lo más importante del workflow no son los análisis sino tres líneas: `permissions: contents: read` (el token del job no puede escribir en el repositorio), `persist-credentials: false` (el token no se queda guardado en `.git/config` para los pasos siguientes) y las versiones fijas de las herramientas. Con eso y con main protegida exigiendo que el job `analisis` pase, como en el lab de CI, ningún cambio entra sin pasar por aquí.

El workflow no incluye el análisis del historial: el historial de este repositorio tiene claves (ya rotadas) y fallaría siempre. Lo que se hace es analizarlo una vez, limpiar o documentar lo que haya, y a partir de ahí vigilar solo lo nuevo, que es lo que hacen el hook y `analizar.sh`.

## Retos

1. Cambia el hook por el framework `pre-commit` (fichero `.pre-commit-config.yaml`) con detect-secrets y bandit. ¿Qué gana el equipo frente a copiar el hook a mano?
2. Escribe una tercera regla de semgrep que detecte `requests.get` o `requests.post` con `verify=False` solo cuando la URL no empiece por `https://localhost`. Con sus casos de prueba.
3. Haz que `analizar.sh` genere los resultados en formato SARIF (`bandit -f sarif`, `semgrep --sarif`, `checkov -o sarif`) y súbelos en el workflow con `github/codeql-action/upload-sarif` para verlos en la pestaña Security de GitHub. ¿Qué permiso nuevo necesita el job?
4. Construye la imagen de `corregido/Dockerfile` y escanéala con Trivy (`trivy image --severity HIGH,CRITICAL`). ¿Cambia algo si usas `python:3.13-alpine` o una imagen distroless?
5. Genera `requirements.txt` con hashes (`pip-compile --generate-hashes` o `uv pip compile --generate-hashes`) y comprueba que pip-audit deja de mostrar el aviso.
6. Pasa gitleaks por el repositorio original y por el limpio (`gitleaks git trabajo/app-pedidos -v`). ¿Encuentra lo mismo que `buscar_secretos_historial.sh`?

## Problemas típicos

| Síntoma | Causa probable |
|---|---|
| `detect-secrets` no encuentra la contraseña de una URL con `example.com` | Tienes checkov en el mismo entorno y te ha instalado `bc-detect-secrets` encima. Comprueba con `pip list \| grep detect`. Reinstala en un entorno limpio y checkov con pipx. |
| semgrep se queda parado unos segundos al arrancar o da errores de red | Intenta consultar `semgrep.dev`. Exporta `SEMGREP_ENABLE_VERSION_CHECK=0` y `SEMGREP_SEND_METRICS=off`, y usa reglas locales en `--config`. |
| semgrep no analiza un fichero | Está dentro de un repositorio de Git y no está versionado, o está en `.gitignore`/`.semgrepignore`. Prueba con `--no-git-ignore`. |
| semgrep encuentra cosas pero el pipeline sale en verde | Falta `--error`. |
| checkov tarda y escupe trazas de `api0.prismacloud.io` | Intenta bajar las guías de las reglas. `BC_SKIP_MAPPING=TRUE`. |
| bandit avisa `Test in comment: ... is not a test name or id, ignoring` | Has escrito texto detrás de `# nosec`. La justificación va en otro comentario. |
| `git filter-repo` dice `Aborting: Refusing to destructively overwrite repo history since this does not look like a fresh clone` | Lo lanzas en tu copia de trabajo. Haz un `git clone --no-local` y trabaja sobre él. |
| El hook no hace nada | `.git/hooks/pre-commit` sin permiso de ejecución, o detect-secrets no está en el `PATH` (activa `.venv` antes de hacer commit). |
| pip-audit da error de resolución o tarda mucho | Lo lanzas sin `--no-deps` y está intentando instalar las versiones viejas en un entorno temporal. Con un `requirements.txt` completamente fijado, `--no-deps --disable-pip`. |

## Limpiar

```bash
./scripts/limpiar.sh          # borra trabajo/ (repositorios y worktree)
./scripts/limpiar.sh --todo   # además .venv y .venv-api
pipx uninstall checkov
rm -rf /tmp/app-pedidos-inicial /tmp/pedidos.db
```
