# Solución

## 1. Por qué el pipeline salió en verde

GitHub da un paso por bueno si el script termina con código 0, y un job por bueno si todos sus pasos lo son. En el original:

- `pytest || true`: cuando `pytest` sale con 1, se ejecuta `true`, que sale con 0. El paso nunca falla.
- `ruff check .` con `continue-on-error: true`: el paso falla, GitHub lo marca con un aviso amarillo y sigue como si nada. El job sale en verde.

Hay un tercer motivo más sutil: aunque hubieran fallado, estaban en el mismo job que el build y el push, sin `needs`, así que tampoco había separación entre "probar" y "publicar". Y nadie miraba el log de un pipeline verde, que es lo normal.

La lección general es que un pipeline que no puede fallar no aporta nada, y da una falsa sensación de seguridad que es peor que no tener ninguno. Si se comprueba algo, su resultado tiene que poder poner el pipeline en rojo.

## 2. Qué podía hacer alguien desde un fork

Con `pull_request_target`, el workflow se ejecuta en el contexto del repositorio base: token con los permisos por defecto (escritura en muchos repositorios) y acceso a los secretos, aunque la PR venga de un fork de un desconocido. El checkout de `github.event.pull_request.head.sha` trae el código del fork, y luego `pip install -e .` y `pytest` lo ejecutan. Basta con cambiar un test o el `pyproject.toml` en la PR para ejecutar lo que se quiera con `REGISTRY_TOKEN` en el entorno y el token de GitHub en `.git/config` (por no tener `persist-credentials: false`).

Con ese acceso se podría publicar una imagen con puerta trasera como `latest` en el registro de la tienda, hacer push a ramas del repositorio o leer el resto de secretos que use el workflow.

Además, el título de la PR iba dentro de un `run` con `${{ }}`. Incluso sin tocar código, un título bien escogido ejecuta comandos en el runner (paso 5). Las dos cosas se arreglan con `pull_request` como disparador y pasando cualquier dato del evento por variables de entorno.

Este tipo de fallo tiene nombre en la comunidad ("pwn request") y ha afectado a proyectos grandes. Por eso zizmor marca `pull_request_target` como error sin más análisis.

## 3. Por qué el cambio podía llegar a main de todas formas

Porque el pipeline solo informa. Sin una regla en main que exija PR y checks en verde, se puede fusionar con todo en rojo o hacer push directo. La protección tiene dos partes que se necesitan entre sí: un pipeline que falle cuando debe y una regla que no deje fusionar cuando falla.

Con la regla del paso 10, además, `strict_required_status_checks_policy` obliga a que la rama esté al día con main. Sin eso, dos PRs que pasan por separado pueden romper main al combinarse.

## 4. El problema de publicar `latest` así

- Se publicaba en cada ejecución, también desde las PRs, antes de revisar ni fusionar nada. Lo que corre en producción podía ser código que nunca entró en main.
- Se publicaba aunque los tests fallaran, porque estaba en el mismo job y no había nada que lo parase.
- `latest` cambia con cada push y no dice de qué commit sale. Si algo falla, no sabes qué versión está corriendo ni a cuál volver. Y si un servidor hace `pull` de `latest` mientras otro no, tienes dos versiones distintas con el mismo nombre.

El workflow nuevo publica solo desde main, después de lint, tests y prueba de humo, con la etiqueta del commit y una etiqueta `main` que se puede mover. Para volver atrás se despliega la etiqueta del commit anterior.

## 5. El redondeo

Un `float` es binario. 2,675 no tiene representación exacta en base 2; el valor guardado es 2,67499999999999982236431605997495353221893310546875, y redondear a dos decimales da 2,67. Lo mismo con 1,005, que se guarda como 1,00499999...

2,625 sí es exacto en binario (2 + 1/2 + 1/8). Ahí el problema es otro: `round()` de Python 3 redondea los empates al par más cercano (redondeo bancario, ROUND_HALF_EVEN), y entre 2,62 y 2,63 el par es 2,62. Ese modo existe para que, sumando muchos redondeos, el error no se acumule siempre hacia arriba, pero no es lo que se espera en una factura.

`Decimal` trabaja en base 10, guarda 2,675 exacto y con `ROUND_HALF_UP` redondea como se hace a mano. Para dinero se usa `Decimal` o enteros en céntimos, nunca `float`.

## 6. Por qué `publicar` no reconstruye la imagen

Porque entonces se publicaría una imagen distinta de la que se ha probado. Aunque el `Dockerfile` y el código sean los mismos, un build posterior puede coger otra versión de la imagen base (la etiqueta `python:3.12-slim-bookworm` se actualiza con parches) u otra versión de setuptools desde PyPI. La prueba de humo habría validado una imagen y a producción iría otra.

La práctica es construir una vez y promocionar ese mismo artefacto. Aquí se hace con `docker save` y un artefacto de Actions, que es sencillo de entender. Otra forma habitual es subir la imagen al registro con una etiqueta provisional en el job que la prueba y, al fusionar, añadirle la etiqueta definitiva sin reconstruir.
