# Integración continua con GitHub Actions: lint, tests y build

Un cambio de una línea en el redondeo deja las facturas un céntimo por debajo y llega a main con el pipeline en verde. En este lab se averigua por qué el pipeline no lo paró, se revisa el workflow con actionlint y zizmor (tenía además dos agujeros de seguridad serios) y se escribe uno nuevo: lint, tests en varias versiones de Python con cobertura mínima, imagen Docker con prueba de humo, publicación solo desde main y una regla que impide fusionar sin pasar por él.

Nivel: intermedio. Conviene haber hecho el [lab de Git en equipo](../git-equipo-ramas-conflictos/README.md) y el [de Dockerfile](../dockerfile-imagen-pequena-segura/README.md). El código es Python, pero no hace falta saber Python para seguirlo.

## El escenario

La tienda online de los labs anteriores (ficticia) tiene un servicio pequeño que calcula los totales de los pedidos: base, descuento e IVA. Lo mantienen dos personas y tiene un workflow de GitHub Actions que montó alguien que ya no está, `workflows/ci.original.yml`.

La semana pasada se fusionó una PR titulada "Simplificar redondeo" (está en `parches/redondeo-simplificado.patch`). El pipeline salió en verde. Tres días después, contabilidad avisa de que algunas facturas no cuadran por un céntimo con el TPV de la tienda física. Al revisar, aparece esto:

- los tests existían y fallaban, pero nadie lo vio;
- el workflow se dispara con `pull_request_target` y hace checkout del código de la PR;
- la imagen `latest` del registro se publicó desde la PR, antes de fusionarla.

Preguntas (respuestas en [SOLUCION.md](SOLUCION.md)):

1. ¿Por qué el pipeline salió en verde con siete tests fallando y dos errores de lint?
2. ¿Qué podría haber hecho alguien desde un fork abriendo una PR contra este repositorio?
3. ¿Por qué el cambio pudo llegar a main aunque hubiera habido un pipeline correcto?
4. ¿Qué problema tiene publicar `ghcr.io/.../precios:latest` como lo hacía el workflow original?
5. ¿Por qué `round(2.675, 2)` da 2.67 y por qué 2,625 euros de IVA se quedan en 2,62?
6. En el workflow nuevo, ¿por qué el job que publica no vuelve a construir la imagen?

## Requisitos

- Python 3.11 o superior, `git`, `make` y `curl`. Con más de una versión de Python instalada se prueba la matriz completa en local.
- `pip install actionlint-py zizmor` para revisar los workflows. El paquete `actionlint-py` trae el binario de actionlint; si además tienes `shellcheck`, actionlint lo usa para revisar los `run:`.
- Para los pasos 9 a 11, una cuenta de GitHub y la CLI `gh` con sesión iniciada (`gh auth login`). Todo lo que se usa entra en el plan gratuito: los minutos de Actions de un repositorio público no se cobran.
- Docker para la parte de la imagen. Sin Docker se puede hacer todo menos el `make build`.

Sobre las salidas: las de los pasos 1 a 8 y 12 son de ejecuciones reales con Python 3.11, 3.12 y 3.13, ruff 0.17.8, pytest 9.1.1, actionlint 1.7.12 y zizmor 1.33.1. La máquina de pruebas no podía descargar de Docker Hub, así que la imagen se construyó con una base local con Python 3.12 en lugar de `python:3.12-slim-bookworm`; con la oficial la salida del build cambia, la prueba de humo no. Los pasos 9 a 11 ocurren en GitHub y no se pudieron ejecutar desde allí: sus salidas son orientativas y están marcadas.

## Qué hay en la carpeta

| Fichero | Para qué |
|---|---|
| `app/` | El servicio de precios: código, tests, `pyproject.toml`, `Makefile`, `Dockerfile` y `humo.sh`. Es lo que va en la raíz del repositorio de prueba. |
| `workflows/ci.original.yml` | El workflow que había, con los fallos. |
| `workflows/ci.yml` | El nuevo. |
| `workflows/zizmor.yml` | Configuración de zizmor para las acciones fijadas por etiqueta. |
| `workflows/regla-main.json` | Regla (ruleset) para proteger main, para la API de GitHub. |
| `parches/redondeo-simplificado.patch` | El cambio que rompió el redondeo. |
| `scripts/preparar_repo.sh` | Crea un repositorio de prueba con `app/` en la raíz y el workflow en `.github/workflows`. |
| `scripts/revisar_workflows.sh` | Pasa actionlint y zizmor a los workflows que le digas. |
| `scripts/simular_inyeccion.sh` | Reproduce en local la inyección por el título de una PR. |
| `scripts/ci_local.sh` | Lo mismo que el pipeline, en tu máquina, para cada versión de Python que tengas. |
| `scripts/limpiar.sh` | Borra entornos, informes e imágenes. |

El workflow nuevo no está en `.github/workflows` de este repositorio a propósito: aquí se ejecutaría contra los labs, no contra la aplicación. Se trabaja en un repositorio aparte.

## Pasos

Los comandos de los pasos 1 a 8 se lanzan desde la carpeta del lab salvo que se diga otra cosa.

### 1. Montar el repositorio de prueba

```bash
./scripts/preparar_repo.sh ~/precios-ci
cd ~/precios-ci
python3 -m venv .venv
. .venv/bin/activate
make instalar
make lint
make test
```

```
repositorio creado en /home/alumno/precios-ci
07bde14 Servicio de precios con pipeline de CI
...
Successfully installed coverage-7.18.0 iniconfig-2.3.1 packaging-26.4 pluggy-1.7.0 precios-tienda-1.4.0 pygments-2.21.1 pytest-9.1.1 pytest-cov-7.1.0 ruff-0.17.8
ruff check .
All checks passed!
ruff format --check .
5 files already formatted
...
Name                  Stmts   Miss Branch BrPart  Cover   Missing
-----------------------------------------------------------------
precios/servidor.py      44      9      8      3    77%   36-37, 40-41, 58-61, 65
-----------------------------------------------------------------
TOTAL                    82      9     20      3    88%

2 files skipped due to complete coverage.
Coverage XML written to file informes/cobertura.xml
Required test coverage of 85.0% reached. Total coverage: 88.24%
============================== 20 passed in 0.70s ==============================
```

El entorno virtual (`.venv`) aísla las dependencias del proyecto de las del sistema. `make instalar` instala las herramientas de `requirements-dev.txt`, con versión fija, y el propio paquete en modo editable (`-e .`), de forma que los cambios en el código se notan sin reinstalar. Puede salir un aviso largo de setuptools sobre "Editable installation"; es genérico y no afecta.

Mira el `Makefile` antes de seguir. La idea que sostiene todo el lab es que el pipeline no tenga lógica propia: llama a `make lint` y `make test`, igual que tú en local. Cuando algo falla en GitHub, lo primero que hago es lanzar el mismo objetivo en mi máquina, y si ahí pasa, la diferencia está en el entorno (versión de Python, una variable, un fichero que no está en Git) y no en el código.

`ruff check` es el linter: busca imports sin usar, variables que no existen, nombres mal puestos. `ruff format --check` comprueba el formato sin tocar nada y falla si algún fichero no está como lo dejaría el formateador. La cobertura mínima del 85 % está en `pyproject.toml` (`fail_under`); si alguien borra tests y baja de ahí, `make test` falla aunque todos los que quedan pasen.

### 2. Reproducir lo que pasó con la PR

En el repositorio de prueba, con el entorno activado:

```bash
git switch -c redondeo-simplificado
git apply /ruta/al/lab/parches/redondeo-simplificado.patch
git commit -qam "Simplificar redondeo"
ruff check . ; echo "codigo de ruff: $?"
pytest -q || true ; echo "codigo del paso: $?"
```

```
F401 [*] `os` imported but unused
 --> precios/calculo.py:7:8
...
F401 [*] `decimal.ROUND_HALF_UP` imported but unused
  --> precios/calculo.py:8:21
...
Found 2 errors.
[*] 2 fixable with `--fix`.
codigo de ruff: 1
FF...FFFF.......F...                                                     [100%]
...
FAILED tests/test_calculo.py::test_redondeo_comercial[2.675-2.68] - Assertion...
FAILED tests/test_calculo.py::test_redondeo_comercial[1.005-1.01] - Assertion...
FAILED tests/test_calculo.py::test_tres_lineas_de_diez_centimos_suman_treinta
FAILED tests/test_calculo.py::test_pedido_con_iva_general - AssertionError: a...
FAILED tests/test_calculo.py::test_iva_que_cae_en_medio_centimo - AssertionEr...
FAILED tests/test_calculo.py::test_pedido_mixto_con_descuento - AssertionErro...
FAILED tests/test_servidor.py::test_total - AssertionError: assert '15.12' ==...
7 failed, 13 passed in 0.57s
codigo del paso: 0
```

Son los dos pasos del workflow original tal cual. GitHub decide si un paso ha ido bien mirando el código de salida del último comando del `run`. `pytest` sale con 1, pero `|| true` ejecuta `true` cuando lo anterior falla, y `true` siempre sale con 0. El lint, por su parte, tenía `continue-on-error: true`, que marca el paso con un aviso y deja el job en verde. Ninguno de los dos podía poner el pipeline en rojo.

Estas dos cosas suelen aparecer por la misma razón: un día un test falla por algo ajeno (un servicio externo caído, un test que depende de la hora), alguien pone `|| true` "para desbloquear" y se queda para siempre. Si un test es inestable, se arregla o se marca como tal y se abre una incidencia; desactivar el resultado de todos no es una opción.

### 3. Entender el fallo del redondeo

No es el tema del lab, pero conviene saber qué ha pillado el test:

```bash
python3 -c "print(round(2.675, 2), round(2.625, 2), repr(1.005))"
```

```
2.67 2.62 1.005
```

Hay dos problemas distintos. 2,675 no se puede guardar exacto en binario; el `float` que lo representa vale 2,67499999..., y por eso redondea hacia abajo. 2,625 sí es exacto (2 + 5/8), pero `round()` de Python usa redondeo bancario: los empates van al par más cercano, y el par es 2,62. En una factura española se espera que 0,005 suba.

El código original usaba `Decimal` con `ROUND_HALF_UP`, que trabaja en base 10 y redondea como se espera. Ojo también a los fallos de formato del paso 2 (`'0.3' != '0.30'`): convertir de `float` a texto pierde los ceros, y otro sistema que compare importes como cadenas también se rompería.

### 4. Revisar el workflow original

Abre `workflows/ci.original.yml` y léelo entero antes de pasarle herramientas. Después:

```bash
actionlint workflows/ci.original.yml
./scripts/revisar_workflows.sh workflows/ci.original.yml
```

```
workflows/ci.original.yml:23:43: "github.event.pull_request.title" is potentially untrusted. avoid using it directly in inline scripts. instead, pass it through an environment variable. see https://docs.github.com/en/actions/reference/security/secure-use#good-practices-for-mitigating-script-injection-attacks for more details [expression]
   |
23 |         run: echo "Probando el cambio ${{ github.event.pull_request.title }}"
   |                                           ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
== workflows/ci.original.yml
   actionlint: 1 error(es)
   zizmor:
     1 x error[dangerous-triggers]
     1 x error[template-injection]
     1 x warning[artipacked]
     1 x warning[excessive-permissions]
```

actionlint es un linter de workflows: valida la sintaxis, que las expresiones `${{ }}` tengan sentido, que los `needs` apunten a jobs que existen y, con shellcheck instalado, los scripts de los `run`. zizmor está centrado en seguridad. Con `zizmor --offline workflows/ci.original.yml` ves el detalle de cada hallazgo con un enlace a su documentación. `--offline` evita que consulte la API de GitHub, así no hace falta token.

Lo que ha encontrado zizmor:

- `dangerous-triggers`: `pull_request_target`. Se explica en el paso siguiente.
- `template-injection`: el título de la PR dentro de un `run`. También en el paso siguiente.
- `artipacked`: `actions/checkout` guarda por defecto el token del job en `.git/config` para que los pasos siguientes puedan hacer `git push`. Si algún paso sube la carpeta como artefacto o la mete en una imagen, el token va dentro. Con `persist-credentials: false` no se guarda.
- `excessive-permissions`: no hay bloque `permissions`, así que el token del job tiene los permisos por defecto del repositorio, que en muchos repositorios antiguos son de escritura.

Y lo que ninguna de las dos herramientas ha marcado, que también está mal:

- `actions/checkout@master`: una rama se mueve con cada commit del proyecto de la acción. Mañana tu pipeline puede ejecutar código distinto sin que cambie una línea de tu repositorio. zizmor no lo ha marcado por la configuración que se usa en este lab, que admite referencias para las acciones `actions/*` (se ve en el paso 6).
- `python-version: 3.x`: coge la última versión estable que haya en el runner. El día que salga una nueva, el pipeline puede cambiar de comportamiento solo.
- `pip install pytest pytest-cov ruff` sin versiones: el mismo problema con las herramientas.
- `docker login ... -p ${{ secrets.REGISTRY_TOKEN }}`: la contraseña acaba en la línea de comandos del proceso. GitHub enmascara los secretos en el log, pero no en todo lo que hagan otros programas con ella. Docker incluso avisa de que uses `--password-stdin`.
- Se construye y publica `latest` en cada ejecución, venga de donde venga.
- No hay `timeout-minutes`. Un test colgado se queda consumiendo hasta el límite de 6 horas por job.

### 5. Inyección por el título de la PR y `pull_request_target`

GitHub sustituye las expresiones `${{ }}` como texto antes de pasarle el script a bash. Si lo que va dentro lo escribe otra persona, esa persona escribe parte de tu script:

```bash
./scripts/simular_inyeccion.sh
```

```
--- 1. Expresion dentro del run (ci.original.yml)
script que recibe bash:
  echo "Probando el cambio Arreglo"; echo "ESTO NO ESTABA EN EL WORKFLOW: $(id -un)"; echo ""
salida:
  Probando el cambio Arreglo
  ESTO NO ESTABA EN EL WORKFLOW: root
  

--- 2. El valor en una variable de entorno (la forma correcta)
script que recibe bash:
  echo "Probando el cambio $TITULO"
salida:
  Probando el cambio Arreglo"; echo "ESTO NO ESTABA EN EL WORKFLOW: $(id -un)"; echo "
```

El título de prueba cierra las comillas del `echo`, mete su propio comando y abre otras comillas para que la sintaxis cuadre. En el runner de GitHub saldría el usuario `runner`; aquí sale el de la máquina donde lo lances. En lugar de un `echo` podría haber un `curl` que mande `env` a un servidor ajeno. En la segunda forma el título llega en una variable de entorno: bash la expande como dato y no vuelve a interpretarla como código. Lo mismo vale para nombres de rama, cuerpos de issues, mensajes de commit y cualquier campo de `github.event` que escriba un usuario.

Ahora el disparador. `pull_request` ejecuta el workflow de la rama de la PR con un token de solo lectura y sin secretos cuando la PR viene de un fork. `pull_request_target` se creó para otra cosa (etiquetar PRs, comentar): ejecuta el workflow de la rama base, con token de escritura y con acceso a los secretos. El workflow original, además, hace checkout de `github.event.pull_request.head.sha`, es decir, del código de la PR. Con eso, cualquiera con una cuenta de GitHub puede abrir una PR desde un fork que cambie `pyproject.toml` o un test, y ese código se ejecuta con `REGISTRY_TOKEN` en el entorno. Ni siquiera hace falta que nadie apruebe la PR.

La regla práctica: para CI, `pull_request`. Si algún día hace falta `pull_request_target`, nunca con checkout del código de la PR.

### 6. Leer el workflow nuevo

Abre `workflows/ci.yml`. Por partes:

```yaml
on:
  pull_request:
  push:
    branches: [main]
  workflow_dispatch:
```

Se ejecuta en cada PR (antes de fusionar, que es cuando sirve), en cada push a main (para publicar la imagen) y a mano desde la pestaña Actions (`workflow_dispatch`).

```yaml
permissions:
  contents: read

concurrency:
  group: ci-${{ github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}
```

`permissions` a nivel de workflow deja el token en solo lectura para todos los jobs, y el que publica pide `packages: write` solo para él. `concurrency` agrupa las ejecuciones por rama: si subes tres commits seguidos a una PR, las dos primeras ejecuciones se cancelan. En main no se cancela nada para que cada commit tenga su imagen.

Los jobs y su orden:

```
lint ──────────┐
test (3.11) ───┤
test (3.12) ───┼──> imagen ──> publicar (solo push a main)
test (3.13) ───┘       │
                       └──> resultado
```

`lint` y las tres variantes de `test` arrancan en paralelo, cada una en una máquina nueva. `imagen` tiene `needs: [lint, test]` y no empieza hasta que todas acaban bien. Separar en jobs tiene un coste (cada uno instala lo suyo) pero da información: en la PR ves "lint bien, test 3.11 mal" sin abrir el log.

Sobre cómo se fijan las acciones: `actions/checkout@v5` usa una etiqueta, que su autor puede mover. Lo más estricto es fijar el hash del commit (`actions/checkout@<40 caracteres> # v5.0.0`), y es lo que zizmor exige por defecto. En este lab, `workflows/zizmor.yml` acepta etiquetas para las acciones de la organización `actions` (las mantiene GitHub) y exige hash para cualquier otra. Es un compromiso habitual; el reto 3 lo endurece.

Y `persist-credentials: false` en todos los checkout, porque ningún paso necesita hacer push.

### 7. Lint y tests: matriz, caché y artefactos

```yaml
  test:
    strategy:
      fail-fast: false
      matrix:
        python: ["3.11", "3.12", "3.13"]
    steps:
      ...
      - uses: actions/setup-python@v6
        with:
          python-version: ${{ matrix.python }}
          cache: pip
          cache-dependency-path: requirements-dev.txt
```

La matriz crea un job por cada valor. `pyproject.toml` dice `requires-python = ">=3.11"`, así que se prueba la mínima que se promete y las siguientes. Ojo con las comillas: sin ellas, YAML lee `3.10` como el número 3.1, y el job pediría Python 3.1.

`fail-fast: false` evita que, cuando falla una versión, GitHub cancele las demás. Si falla solo la 3.11, sabes que es algo de esa versión; si las cancela, no lo sabes.

`cache: pip` guarda la caché de descargas de pip entre ejecuciones. La clave incluye un hash de `requirements-dev.txt`, de modo que cuando cambias una versión la caché se invalida sola.

El paso que guarda los informes lleva `if: ${{ !cancelled() }}`. Por defecto un paso solo se ejecuta si todo lo anterior ha ido bien, y los informes de tests interesan justo cuando han fallado. `always()` también valdría, pero subiría informes incluso de ejecuciones canceladas.

Antes de subir nada a GitHub, lo mismo en local con las tres versiones:

```bash
./scripts/ci_local.sh
```

```
== python 3.11
All checks passed!
5 files already formatted
...
Required test coverage of 85.0% reached. Total coverage: 88.24%
============================== 20 passed in 0.63s ==============================
== python 3.11: bien
== python 3.12
...
== python 3.12: bien
== python 3.13
...
== python 3.13: bien
== imagen
...
estado del contenedor: healthy
{"estado": "ok", "version": "1.4.0"}
{"base": "12.50", "descuento": "0.00", "iva": "2.63", "total": "15.13"}
uid dentro del contenedor: 10001
prueba de humo superada
== imagen: bien

versiones probadas: 3, fallos: 0
```

Si solo tienes una versión de Python, el script se salta las otras y lo dice. Sin Docker, se salta la imagen.

Para ver que la cobertura mínima muerde, borra los tests del servidor y lanza `make test` en el repositorio de prueba:

```bash
git rm -q tests/test_servidor.py
make test
git checkout HEAD -- tests/test_servidor.py
```

```
FAIL Required test coverage of 85.0% not reached. Total coverage: 49.02%
============================== 15 passed in 0.11s ==============================
make: *** [Makefile:31: test] Error 1
```

Los 15 tests que quedan pasan, y aun así falla. Un umbral de cobertura no dice que los tests sean buenos, pero sí avisa de que alguien ha quitado muchos.

### 8. La imagen: construir una vez, probar y publicar esa misma

```yaml
  imagen:
    needs: [lint, test]
    steps:
      ...
      - run: make build ETIQUETA="${GITHUB_SHA::12}"
      - run: make humo ETIQUETA="${GITHUB_SHA::12}"
      - run: docker save "precios:${GITHUB_SHA::12}" | gzip > imagen.tar.gz
      - uses: actions/upload-artifact@v4
```

La etiqueta son los 12 primeros caracteres del commit (`${VAR::12}` es sintaxis de bash). Así, mirando la imagen que corre en producción, sabes de qué commit sale. `latest` no dice nada y cambia cada vez.

`humo.sh` arranca el contenedor, espera a que su `HEALTHCHECK` diga `healthy`, pide `/salud` y un total, y comprueba que no corre como root. No sustituye a los tests; comprueba lo que los tests no ven: que la imagen arranca, que el paquete está instalado y que el puerto es el que se espera. Durante el build verás `useradd warning: precios's uid 10001 is greater than SYS_UID_MAX 999`; es un aviso por usar un uid alto con `--system`, a propósito, para que no coincida con usuarios del anfitrión.

Después se exporta la imagen como artefacto. El job `publicar` la descarga, la carga con `docker load` y la sube:

```yaml
  publicar:
    if: github.event_name == 'push' && github.ref == 'refs/heads/main'
    needs: imagen
    permissions:
      contents: read
      packages: write
```

Solo se ejecuta con un push a main, es decir, después de fusionar. En una PR aparece como omitido (skipped). Es el único job con permiso para escribir en el registro, y el token llega en una variable de entorno y entra en `docker login` por `--password-stdin`. Se publican dos etiquetas: la del commit y `main`, que siempre apunta a lo último fusionado. `${PROPIETARIO,,}` pasa el nombre a minúsculas, porque el registro no admite mayúsculas y los nombres de usuario de GitHub sí las tienen.

El artefacto de unos 60 MB se borra al día (`retention-days: 1`). No hace falta más: solo sirve para pasar la imagen de un job a otro.

### 9. Subirlo a GitHub

Desde el repositorio de prueba, en main. Hazlo público: no tiene nada sensible, los minutos de Actions son gratis en repositorios públicos y las reglas del paso 10 en una cuenta gratuita solo funcionan en ellos.

```bash
git switch main
gh repo create precios-ci --public --source=. --push
gh run list --limit 3
gh run watch
```

Salida orientativa (no se pudo ejecutar desde la máquina de pruebas):

```
✓ Created repository TU-USUARIO/precios-ci on GitHub
✓ Added remote https://github.com/TU-USUARIO/precios-ci.git
✓ Pushed commits to https://github.com/TU-USUARIO/precios-ci.git
STATUS  TITLE                                   WORKFLOW  BRANCH  EVENT  ID
*       Servicio de precios con pipeline de CI  ci        main    push   12345678901
...
✓ main ci · 12345678901
Triggered via push less than a minute ago

JOBS
✓ lint in 21s
✓ test (3.11) in 24s
✓ test (3.12) in 22s
✓ test (3.13) in 25s
✓ imagen in 48s
✓ resultado in 3s
✓ publicar in 19s
```

`gh run watch` sigue la ejecución en la terminal. En la web, la pestaña Actions enseña lo mismo con el log de cada paso y, abajo del resumen, los artefactos (`informes-python-3.11`, etc.). La imagen aparece en tu perfil, en Packages. Los paquetes nuevos se crean privados; si quieres descargarla sin iniciar sesión, cambia la visibilidad en los ajustes del paquete.

Si tu repositorio es antiguo, revisa en Settings > Actions > General que "Workflow permissions" esté en "Read repository contents and packages permissions". El bloque `permissions` del workflow manda igualmente, pero es mejor que el valor por defecto sea el seguro.

### 10. Proteger main

Sin esto, el pipeline informa pero no impide nada: cualquiera con permiso puede fusionar en rojo o hacer push directo. La regla está en `workflows/regla-main.json`:

- prohíbe borrar main y los push forzados (`deletion`, `non_fast_forward`);
- obliga a pasar por PR (`pull_request`), con cero aprobaciones porque en el repositorio de prueba estás tú solo; en un equipo serían una o dos;
- exige que el check `resultado` esté en verde y que la rama esté al día con main (`strict_required_status_checks_policy`).

```bash
gh api -X POST repos/{owner}/{repo}/rulesets --input /ruta/al/lab/workflows/regla-main.json --jq '.id, .name, .enforcement'
```

Salida orientativa:

```
3141592
main protegida
active
```

`gh api` rellena `{owner}` y `{repo}` con los del repositorio de la carpeta actual. También se puede crear desde Settings > Rules > Rulesets con los mismos valores.

Por qué `resultado` y no los checks de cada job: los nombres de los jobs de una matriz llevan el valor (`test (3.11)`). Si mañana añades la 3.14 y quitas la 3.11, tendrías que acordarte de cambiar la regla, y mientras tanto la regla exigiría un check que ya no existe y bloquearía todas las PRs. El job `resultado` depende de los demás, se ejecuta siempre (`if: always()`) y falla si alguno no ha terminado en `success`. Sin el `always()`, cuando falla un test `resultado` saldría como omitido, y GitHub trata un check omitido como superado.

### 11. La PR rota, ahora en rojo

La rama `redondeo-simplificado` del paso 2 sigue en el repositorio de prueba:

```bash
git push -u origin redondeo-simplificado
gh pr create --fill
gh pr checks --watch
```

Salida orientativa:

```
https://github.com/TU-USUARIO/precios-ci/pull/1
...
X lint         1/1  23s  https://github.com/TU-USUARIO/precios-ci/actions/runs/.../job/...
X test (3.11)  1/1  25s  ...
X test (3.12)  1/1  24s  ...
X test (3.13)  1/1  26s  ...
- imagen          0     ...
X resultado    1/1   3s  ...
```

`imagen` sale omitido porque sus `needs` han fallado, y `publicar` ni aparece porque su `if` no se cumple en una PR. En la página de la PR el botón de fusionar queda bloqueado con "Required status check "resultado" is failing". Descarga los informes de una de las versiones con `gh run download` y abre `tests.xml`: es el formato JUnit, el que entienden casi todas las herramientas que pintan resultados de tests.

Para arreglarlo, deshaz el cambio con un commit nuevo y súbelo:

```bash
git revert --no-edit HEAD
git push
gh pr checks --watch
```

Los checks vuelven a ejecutarse con el commit nuevo y la PR se puede fusionar. En una situación real lo correcto sería hablar con quien hizo el cambio: si buscaba rendimiento, `quantize` sobre `Decimal` no va a ser el cuello de botella de este servicio.

### 12. Comprobación final

Desde la carpeta del lab:

```bash
./scripts/revisar_workflows.sh workflows/ci.original.yml workflows/ci.yml; echo "codigo: $?"
```

```
== workflows/ci.original.yml
   actionlint: 1 error(es)
   zizmor:
     1 x error[dangerous-triggers]
     1 x error[template-injection]
     1 x warning[artipacked]
     1 x warning[excessive-permissions]
== workflows/ci.yml
   actionlint: sin errores
   zizmor: sin hallazgos
codigo: 1
```

Sale con 1 porque el original tiene hallazgos. Con solo `workflows/ci.yml` sale con 0, y así se podría usar como un job más del pipeline para que nadie vuelva a meter un `pull_request_target` sin que se note.

## Retos

1. Añade un job que pase `revisar_workflows.sh` (o actionlint y zizmor directamente) a `.github/workflows/` en cada PR. Haz que forme parte de `resultado`.
2. Configura Dependabot (`.github/dependabot.yml`) para `pip` y `github-actions`. Mira qué PRs abre y si el pipeline las valida.
3. Fija todas las acciones por hash con un comentario de la versión, quita la excepción de `zizmor.yml` y comprueba que zizmor sigue limpio. Dependabot sabe actualizar acciones fijadas así.
4. Añade un `paths-ignore` para que cambiar solo el README no lance todo el pipeline. Luego piensa qué pasa con la regla de main en una PR que solo toca el README, porque `resultado` no llegaría a ejecutarse.
5. Sustituye `docker save` y el artefacto por `docker/build-push-action` con caché de BuildKit en GitHub (`cache-from: type=gha`). Compara los tiempos de una segunda ejecución.
6. Instala `act` y ejecuta el job `lint` en local con Docker. Averigua qué no puede simular bien.

## Problemas típicos

| Síntoma | Causa probable |
|---|---|
| El workflow no aparece en Actions | No está en `.github/workflows/` de la rama por defecto, o el YAML no es válido. `actionlint` lo dice. |
| `make: ruff: No such file or directory` en local | El entorno virtual no está activado o falta `make instalar`. |
| En CI falla `ruff format --check` y en local no | Tienes otra versión de ruff fuera del entorno. `which ruff` y compara con `requirements-dev.txt`. |
| `Required test coverage of 85.0% not reached` | Se han quitado tests o se ha añadido código sin probar. Mira la columna Missing. |
| `denied: permission_denied: write_package` al publicar | Falta `packages: write` en el job, o el paquete ya existía ligado a otro repositorio. En los ajustes del paquete, "Manage Actions access", añade el repositorio con permiso de escritura. |
| `invalid reference format: repository name must be lowercase` | El nombre del registro lleva mayúsculas. De ahí el `${PROPIETARIO,,}`. |
| La PR se queda en "Expected — Waiting for status to be reported" | La regla exige un check con un nombre que el workflow no produce, o el workflow no se ha disparado (por ejemplo, por un `paths-ignore`). |
| La PR se puede fusionar con tests en rojo | No hay regla en main, o exige un check que sale omitido. Revisa el `if: always()` de `resultado`. |

## Limpiar

En GitHub, si ya no quieres el repositorio de prueba, bórralo (borrar repositorios necesita un permiso extra en `gh`):

```bash
gh auth refresh -s delete_repo
gh repo delete TU-USUARIO/precios-ci
```

La imagen no se borra con el repositorio: está en tu perfil, Packages, `precios`, Package settings, Delete this package.

En local, desde la carpeta del lab:

```bash
./scripts/limpiar.sh ~/precios-ci
```

Borra los entornos virtuales e informes de `app/`, las imágenes `precios:*` si hay Docker, y el repositorio de prueba después de pedir confirmación.
