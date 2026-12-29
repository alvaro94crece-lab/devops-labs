# Solución

## 1. Las claves que se quitaron en junio

Siguen expuestas. Quitar una línea en un commit nuevo no borra nada: los commits `9828e33` y `fbbca86` siguen teniendo `config.py` con las claves, y cualquiera que haya clonado el repositorio desde marzo (o que lo clone hoy) las tiene en su `.git`. Lo enseñan `git log -S` y `buscar_secretos_historial.sh` en el paso 4.

Lo primero es rotarlas, y no reescribir el historial. El motivo es de tiempos: desde marzo la clave ha podido copiarse a portátiles, a la caché de un runner de CI, a un fork o a un servicio que indexa repositorios. Reescribir el historial no llega a ninguna de esas copias. Desactivar la clave en IAM, sí: a partir de ese momento no vale para nada, esté donde esté. El orden práctico es:

1. Desactivar la clave (no borrarla todavía) y crear la nueva, o mejor, pasar la aplicación a un rol de IAM y no usar claves de acceso.
2. Revisar en CloudTrail qué se hizo con esa clave desde que se subió, sobre todo desde IPs que no sean las de la empresa. Es lo que se hace en el lab de CloudTrail de cloud-labs.
3. Borrar la clave cuando la aplicación ya funcione con la nueva.
4. Decidir si se reescribe el historial. Con la clave rotada ya no es urgente; se hace por higiene y para que los escáneres no vuelvan a saltar, coordinándolo con todo el equipo porque cambian todos los hashes.

Con la contraseña de la base de datos pasa lo mismo, con un matiz: lleva en el repositorio desde el primer commit y sigue en el último. Hay que cambiarla en PostgreSQL y en donde la lea la aplicación.

## 2. Por qué bandit no ve la contraseña y detect-secrets no ve la inyección

Porque buscan cosas distintas de formas distintas.

bandit analiza el árbol sintáctico de Python y busca construcciones peligrosas: llamadas a funciones concretas con argumentos concretos (`subprocess` con `shell=True`, `yaml.load` con `Loader`, `requests` con `verify=False`). Para contraseñas tiene reglas (B105, B106, B107) que solo miran variables o argumentos cuyo nombre parece de contraseña, como `password = "..."`. `DATABASE_URL` no lo parece, y la contraseña va dentro de una cadena más larga.

detect-secrets no entiende Python: lee texto línea a línea y busca formas de secreto (URL con `usuario:clave@`, prefijos conocidos como `AKIA`, cadenas con mucha entropía). Una consulta SQL construida con una f-string no tiene ninguna de esas formas.

Y las dos fallan con lo que semgrep sí ve gracias a la regla propia: un token sin entropía alta como valor por defecto de `os.environ.get`. Ninguna herramienta lo cubre todo, y cada una tiene sus puntos ciegos documentados (o no). Por eso un pipeline de seguridad combina varias, y por eso conviene saber qué busca cada una en vez de leer solo el "0 issues".

## 3. Por qué el hook no basta y hace falta CI

El hook está en `.git/hooks`, que no forma parte del repositorio. Cada persona tiene que instalarlo a mano, y quien no lo instala, o quien clona en otra máquina, no lo tiene. Además se salta con `git commit --no-verify`, y los commits hechos desde la web de GitHub o con otras herramientas no pasan por él.

El hook es útil porque avisa antes de que el secreto salga del portátil, que es el único momento en el que no hay que rotar nada. Pero el control es el job de CI, que se ejecuta en un sitio que nadie controla individualmente, y la regla de protección de main que exige que ese job pase. Lo uno sin lo otro deja huecos: CI sin hook avisa cuando el secreto ya está en GitHub, y hook sin CI depende de la buena voluntad de cada uno.

## 4. B404 y los `# nosec`

B404 no es un fallo. Es un aviso de que el módulo `subprocess` permite ejecutar programas y conviene mirar cómo se usa. Por eso tiene severidad baja: bandit no ha visto nada malo, solo algo que merece una revisión. La revisión de verdad la hacen B602 (con shell) y B603 (sin shell), que miran cada llamada.

Un `# nosec` está justificado cuando alguien ha revisado el caso concreto y puede explicar por qué no es un problema. En `corregido/app.py`, la orden va en una lista fija, sin shell, y el único dato que viene de fuera (el mes) se valida antes con una expresión regular estricta. Eso es justificable y queda escrito encima de la línea.

Reglas para que los `nosec` no se conviertan en una forma de apagar el análisis:

- siempre con el código de la regla (`# nosec B603`), nunca solo `# nosec`;
- con la justificación en un comentario al lado, que se ve en la revisión de la PR;
- vigilando el contador de "potential issues skipped" del informe de bandit.

Si un `nosec` no se puede justificar en una frase, lo que toca es cambiar el código.

## 5. boto3 sin vulnerabilidades no quiere decir sin riesgo

pip-audit con `--no-deps` solo analiza lo que está en el fichero, y el `requirements.txt` heredado solo fija las dependencias directas. boto3 1.26.0 arrastra botocore 1.29.x, s3transfer, jmespath, python-dateutil y urllib3, y ninguno estaba en el análisis salvo urllib3, que alguien había fijado a mano.

Hay más: botocore 1.29 exige `urllib3<1.27`. Es decir, boto3 1.26 obliga a quedarse en la rama 1.26 de urllib3, que en el análisis sale con 10 vulnerabilidades distintas, varias de ellas arregladas solo en la 2.x. El riesgo de la línea de boto3 no está en boto3 sino en lo que impide actualizar.

Por eso el `requirements.txt` corregido fija todo el árbol (20 paquetes, generado con `pip freeze` desde un entorno limpio) y se mantiene aparte `requirements.in` con las dependencias directas. Así pip-audit ve todo lo que se va a instalar y la imagen que se construye es la misma que se analizó.
