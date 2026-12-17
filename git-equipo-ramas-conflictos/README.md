# Git en equipo: ramas, conflictos y una rama main que no se puede romper

Primer lab de DevOps. Dos personas trabajan sobre el mismo repositorio, se pisan el trabajo con un `push --force` y a partir de ahí se monta un flujo con ramas, revisión, protección de `main` y reversión de cambios. Todo en local: un repositorio bare hace de GitHub y dos carpetas hacen de los portátiles de cada persona.

Git es lo primero que se da por supuesto en cualquier puesto de DevOps, y lo que se pregunta en las entrevistas no es `git commit`, sino qué haces cuando hay un conflicto, por qué no se hace `push --force` a main o cómo deshaces un cambio que ya está en producción.

Nivel: básico. Hace falta saber hacer commits y moverse por la terminal.

## El escenario

Una tienda online pequeña (ficticia) guarda en un repositorio `web-tienda` la configuración de nginx y el script de despliegue. Lo tocan Ana y Bruno, los dos directamente sobre `main`. La semana pasada un cambio de Ana desapareció del repositorio y nadie sabe muy bien cómo.

Te piden reproducir qué pasó, recuperar lo perdido y montar un flujo de trabajo para que no vuelva a ocurrir: cada cambio en su rama, revisión antes de entrar en `main`, y `main` protegida contra pushes forzados.

Preguntas para cuando lo presentes (respuestas en [SOLUCION.md](SOLUCION.md)):

1. ¿Por qué Git rechazó el primer push de Bruno, y qué hizo exactamente `git push --force`?
2. En el paso 3, `git pull --rebase` hace desaparecer el commit de Ana de su propio portátil. ¿Por qué?
3. ¿Qué diferencia hay entre `--force` y `--force-with-lease`? ¿Basta con usar siempre el segundo?
4. Para deshacer un cambio que ya está en `main`, ¿por qué `git revert` y no `git reset`? ¿Qué significa el `-m 1`?
5. ¿Cuándo usarías merge y cuándo rebase?

## Requisitos

- Linux, macOS o WSL con Git 2.35 o posterior (por `merge.conflictStyle zdiff3`). Se ha probado con Git 2.43.
- Nada más. No hace falta cuenta de GitHub ni red: el "GitHub" es una carpeta.

Todo se crea en `/tmp/lab-git`. Los scripts ponen nombre y correo en cada clon (Ana Ejemplo y Bruno Ejemplo), así que tu configuración global de Git no se usa ni se toca.

Ojo: si en tu `~/.gitconfig` tienes `commit.gpgsign = true`, los commits iniciales tendrán otros hashes que los del README. No pasa nada, solo cambian los números.

## Qué hay en la carpeta

| Fichero | Para qué |
|---|---|
| `scripts/preparar.sh` | Crea el remoto (`/tmp/lab-git/remoto/web-tienda.git`) con tres commits iniciales y los clones de Ana y Bruno. |
| `hooks/pre-receive` | Hook de servidor que protege `main`: sin push forzado, sin borrado y solo se entra con un merge. |
| `scripts/comprobar.sh` | Revisa que el remoto ha quedado como pide el lab. |
| `scripts/limpiar.sh` | Borra `/tmp/lab-git`. |
| `ejemplo-github/pull_request_template.md` | Plantilla de PR para usar en un repo real de GitHub. |

## Pasos

Conviene tener dos terminales abiertas, una en `/tmp/lab-git/ana` y otra en `/tmp/lab-git/bruno`. En cada paso se indica en cuál va cada comando. Los hashes de los commits que hagas tú serán distintos de los de aquí, porque dependen de la hora.

### 1. Montar el escenario

Desde la carpeta del lab:

```bash
./scripts/preparar.sh
git -C /tmp/lab-git/remoto/web-tienda.git log --oneline --graph
```

```
listo:
  remoto  /tmp/lab-git/remoto/web-tienda.git
  ana     /tmp/lab-git/ana
  bruno   /tmp/lab-git/bruno
* c3765c4 Script de despliegue con rsync
* d707223 Configuracion de nginx para la tienda
* 872c841 Primer commit: README
```

Un repositorio bare (`git init --bare`) es un repositorio sin carpeta de trabajo: solo tiene lo que hay dentro de `.git`. Es lo que tiene GitHub en sus servidores y por eso se puede hacer push contra él. Los clones de Ana y Bruno tienen como `origin` esa carpeta en vez de una URL, pero Git trabaja exactamente igual.

`git -C ruta` lanza el comando como si estuvieras en esa carpeta. Se usa mucho en scripts.

### 2. Reproducir el desastre

En la terminal de Ana:

```bash
sed -i 's/server_name tienda.example.com;/server_name tienda.example.com www.tienda.example.com;/' nginx/tienda.conf
git commit -am 'Añadir www al server_name'
git push
```

```
[main 3128eba] Añadir www al server_name
 1 file changed, 1 insertion(+), 1 deletion(-)
To /tmp/lab-git/remoto/web-tienda.git
   c3765c4..3128eba  main -> main
```

Bruno no ha hecho `pull` y cambia otro fichero. En su terminal:

```bash
sed -i 's|rsync -a --delete web/|rsync -a --delete --exclude .git web/|' desplegar.sh
git commit -am 'No copiar .git al servidor'
git push
```

```
[main 3a80cce] No copiar .git al servidor
 1 file changed, 1 insertion(+), 1 deletion(-)
To /tmp/lab-git/remoto/web-tienda.git
 ! [rejected]        main -> main (fetch first)
error: failed to push some refs to '/tmp/lab-git/remoto/web-tienda.git'
hint: Updates were rejected because the remote contains work that you do not
hint: have locally. ...
```

Git rechaza el push porque en el remoto hay un commit (el de Ana) que Bruno no tiene. Aceptarlo obligaría a tirar ese commit. Hasta aquí Git ha hecho su trabajo. Lo que hizo Bruno fue esto:

```bash
git push --force
git -C ../remoto/web-tienda.git log --oneline
```

```
To /tmp/lab-git/remoto/web-tienda.git
 + 3128eba...3a80cce main -> main (forced update)
3a80cce No copiar .git al servidor
c3765c4 Script de despliegue con rsync
d707223 Configuracion de nginx para la tienda
872c841 Primer commit: README
```

El `+` y el `forced update` son la única pista. El commit de Ana ya no está en el remoto, y Bruno no ha visto ningún aviso de que haya tirado nada.

### 3. Recuperar el commit (y una trampa de `pull --rebase`)

En la terminal de Ana:

```bash
git fetch
git status -sb | head -1
git log --oneline --graph --all
```

```
From /tmp/lab-git/remoto/web-tienda
 + 3128eba...3a80cce main       -> origin/main  (forced update)
## main...origin/main [ahead 1, behind 1]
* 3128eba Añadir www al server_name
| * 3a80cce No copiar .git al servidor
|/  
* c3765c4 Script de despliegue con rsync
* d707223 Configuracion de nginx para la tienda
* 872c841 Primer commit: README
```

`git fetch` descarga lo nuevo del remoto sin tocar tus ramas. `ahead 1, behind 1` significa que la rama de Ana y la del remoto se han separado: cada una tiene un commit que la otra no tiene. El grafo lo enseña mejor que cualquier explicación. Lo primero que miro siempre cuando algo no cuadra con un remoto es `git log --oneline --graph --all`.

Lo normal sería hacer `git pull --rebase` para poner el commit de Ana encima del de Bruno:

```bash
git pull --rebase
git log --oneline
```

```
Successfully rebased and updated refs/heads/main.
3a80cce No copiar .git al servidor
c3765c4 Script de despliegue con rsync
d707223 Configuracion de nginx para la tienda
872c841 Primer commit: README
```

El commit de Ana ha desaparecido también de su portátil, sin ningún error. No es un fallo de Git, es una función (`--fork-point`) que en este caso concreto juega en contra; la explicación está en SOLUCION.md. Lo importante ahora es que en Git casi nada se pierde de verdad mientras no pasen semanas. `git reflog` guarda todos los sitios por los que ha pasado `HEAD`:

```bash
git reflog -6
```

```
3a80cce HEAD@{0}: pull --rebase (finish): returning to refs/heads/main
3a80cce HEAD@{1}: pull --rebase (start): checkout 3a80cce88129df3dabd2d7ee09a574b797f34877
3128eba HEAD@{2}: commit: Añadir www al server_name
c3765c4 HEAD@{3}: clone: from /tmp/lab-git/remoto/web-tienda.git
```

Ahí está `3128eba`. `cherry-pick` copia ese commit encima de lo que tienes ahora (usa tu hash):

```bash
git cherry-pick 3128eba
git push
```

```
[main 7fe76fd] Añadir www al server_name
 Date: Thu Dec 17 16:01:02 2026 +0100
 1 file changed, 1 insertion(+), 1 deletion(-)
To /tmp/lab-git/remoto/web-tienda.git
   3a80cce..7fe76fd  main -> main
```

El commit nuevo tiene otro hash (`7fe76fd`) porque tiene otro padre, pero el cambio es el mismo. En la terminal de Bruno, `git pull` para ponerse al día.

### 4. `--force-with-lease`

Hay situaciones en las que forzar el push es lo correcto (lo verás en el paso 8, con una rama propia después de un rebase). Para esas, existe una versión segura. Ana sube un cambio. En su terminal:

```bash
echo 'Para desplegar: ./desplegar.sh desde la raiz del repo.' >> README.md
git commit -qam 'README: como desplegar' && git push -q
```

Bruno, sin hacer `pull`, hace un commit e intenta forzar con `--force-with-lease`:

```bash
sed -i '2a # Uso: ./desplegar.sh (necesita acceso SSH a web1)' desplegar.sh
git commit -qam 'Comentario de uso en desplegar.sh'
git push --force-with-lease
```

```
To /tmp/lab-git/remoto/web-tienda.git
 ! [rejected]        main -> main (stale info)
error: failed to push some refs to '/tmp/lab-git/remoto/web-tienda.git'
```

`--force-with-lease` solo fuerza si el remoto sigue estando donde tú lo viste la última vez (lo que tienes en `origin/main`). Como Ana ha subido algo que Bruno no ha descargado, se niega: `stale info`, información caducada. Con esto el paso 2 no habría pasado. Bruno hace lo correcto:

```bash
git pull --rebase
git push
```

```
From /tmp/lab-git/remoto/web-tienda
   7fe76fd..377eb05  main       -> origin/main
Successfully rebased and updated refs/heads/main.
To /tmp/lab-git/remoto/web-tienda.git
   377eb05..d81dbab  main -> main
```

Esta vez el rebase sí funciona como se espera, porque nadie ha reescrito la historia del remoto.

### 5. Proteger `main` con un hook

Las buenas intenciones no bastan, así que se impone en el servidor. Desde la carpeta del lab:

```bash
cp hooks/pre-receive /tmp/lab-git/remoto/web-tienda.git/hooks/pre-receive
chmod +x /tmp/lab-git/remoto/web-tienda.git/hooks/pre-receive
```

Un hook `pre-receive` es un script que Git ejecuta en el servidor antes de aceptar cada push. Recibe una línea por cada rama que se intenta actualizar, con el hash antiguo, el nuevo y el nombre, y si sale con un código distinto de 0 el push se rechaza entero. Este comprueba tres cosas sobre `main`: que no se borre, que el `main` antiguo siga dentro del nuevo (si no, es un push forzado) y que todo lo que entra directamente sea un merge. Ábrelo, son 50 líneas comentadas.

Prueba que funciona. En la terminal de Bruno:

```bash
git reset --hard HEAD~1
git push --force
git reset --hard origin/main
```

```
HEAD is now at 377eb05 README: como desplegar
remote: RECHAZADO: push forzado a main. Se perderian commits:
remote: d81dbab Comentario de uso en desplegar.sh
To /tmp/lab-git/remoto/web-tienda.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/tmp/lab-git/remoto/web-tienda.git'
HEAD is now at d81dbab Comentario de uso en desplegar.sh
```

Las líneas con `remote:` las escribe el hook. Fíjate en que ahora pone `remote rejected` y no `rejected`: lo ha rechazado el servidor, no tu Git, y ningún `--force` lo salta. El último `reset` deja a Bruno como estaba.

En GitHub esto mismo se configura sin scripts, en Settings, Rules, Rulesets (o Branches, en la vista clásica): impedir force push, impedir borrar la rama y exigir pull request con al menos una aprobación. Este hook es la versión casera para entender qué hace por debajo.

### 6. Cada cambio en su rama

Ana quiere añadir cabeceras de seguridad y, por costumbre, lo hace en `main`. En su terminal, `git pull -q` y luego edita `nginx/tienda.conf` y añade estas dos líneas debajo de `index index.html;`, dejando una línea en blanco antes y otra después:

```nginx
    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "SAMEORIGIN" always;
```

```bash
git commit -qam 'Cabeceras de seguridad en nginx'
git push
```

```
remote: RECHAZADO: dda33b2 Cabeceras de seguridad en nginx
remote:   A main solo se sube con un merge desde una rama (git merge --no-ff).
To /tmp/lab-git/remoto/web-tienda.git
 ! [remote rejected] main -> main (pre-receive hook declined)
```

No hace falta deshacer nada. Se crea una rama donde está ahora (el commit va con ella) y se devuelve `main` a donde está el remoto:

```bash
git switch -c feature/cabeceras-seguridad
git branch -f main origin/main
git push -u origin feature/cabeceras-seguridad
```

```
Switched to a new branch 'feature/cabeceras-seguridad'
branch 'main' set up to track 'origin/main'.
To /tmp/lab-git/remoto/web-tienda.git
 * [new branch]      feature/cabeceras-seguridad -> feature/cabeceras-seguridad
branch 'feature/cabeceras-seguridad' set up to track 'origin/feature/cabeceras-seguridad'.
```

`git branch -f main origin/main` mueve la etiqueta `main` sin cambiar de rama ni tocar ficheros. `-u` en el push deja la rama local enlazada con la remota, para que luego baste con `git push` y `git pull`.

A la vez, Bruno añade caché para los ficheros estáticos, en su propia rama desde el principio. En su terminal, `git switch -c feature/cache-estaticos` y añade en el mismo sitio (debajo de `index index.html;`):

```nginx
    location ~* \.(css|js|png|jpg|svg)$ {
        expires 7d;
    }
```

```bash
git commit -qam 'Cache de 7 dias para estaticos'
git push -u origin feature/cache-estaticos
```

Los dos han tocado las mismas líneas del mismo fichero. Eso va a dar un conflicto.

### 7. Revisar y fusionar la rama de Ana

En GitHub esto sería abrir una pull request, que otro la revise y pulsar "Merge". Aquí se hace a mano. En la terminal de Ana:

```bash
git switch main
git pull
git log --oneline main..feature/cabeceras-seguridad
git merge --no-ff feature/cabeceras-seguridad -m 'Merge: cabeceras de seguridad (PR de Ana)'
git push
git push origin --delete feature/cabeceras-seguridad
git branch -d feature/cabeceras-seguridad
```

```
dda33b2 Cabeceras de seguridad en nginx
Merge made by the 'ort' strategy.
 nginx/tienda.conf | 3 +++
 1 file changed, 3 insertions(+)
To /tmp/lab-git/remoto/web-tienda.git
   d81dbab..d58c2cb  main -> main
To /tmp/lab-git/remoto/web-tienda.git
 - [deleted]         feature/cabeceras-seguridad
Deleted branch feature/cabeceras-seguridad (was dda33b2).
```

`main..rama` son los commits que están en la rama y no en `main`, o sea, lo que trae la PR. Para ver el diff completo sería `git diff main...rama` (tres puntos: cambios desde que la rama salió de main).

`--no-ff` obliga a crear un commit de merge aunque Git pudiera simplemente avanzar `main` hasta la rama (fast-forward). Así queda en la historia un punto que dice "aquí entró esta PR", y es lo que el hook exige. Es lo que hace el botón "Create a merge commit" de GitHub.

Las ramas ya fusionadas se borran. Una rama de feature vive lo que dura el cambio, no más.

### 8. Resolver un conflicto con rebase

Bruno tiene que actualizar su rama con lo que acaba de entrar en `main` antes de pedir el merge. En su terminal:

```bash
git fetch
git rebase origin/main
```

```
Auto-merging nginx/tienda.conf
CONFLICT (content): Merge conflict in nginx/tienda.conf
error: could not apply ac9c499... Cache de 7 dias para estaticos
hint: Resolve all conflicts manually, mark them as resolved with
hint: "git add/rm <conflicted_files>", then run "git rebase --continue".
```

`git rebase origin/main` coge los commits de la rama de Bruno y los vuelve a aplicar uno a uno encima del `main` actual, como si hubiera empezado su trabajo ahora. El primero (y único) choca con el de Ana. `git status` dice qué fichero está en conflicto (`both modified`). Miramos el fichero:

```
    index index.html;

<<<<<<< HEAD
    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "SAMEORIGIN" always;
||||||| parent of ac9c499 (Cache de 7 dias para estaticos)
=======
    location ~* \.(css|js|png|jpg|svg)$ {
        expires 7d;
    }
>>>>>>> ac9c499 (Cache de 7 dias para estaticos)

    location / {
```

Hay tres bloques porque el lab activa `merge.conflictStyle zdiff3`, y es lo primero que recomiendo configurar (`git config --global merge.conflictStyle zdiff3`). Arriba, entre `<<<<<<<` y `|||||||`, lo que ya hay en la base sobre la que estás aplicando (en un rebase, `HEAD` es `main`, no tu rama: es al revés que en un merge y confunde a todo el mundo). En medio, cómo estaba antes de que nadie lo tocara: aquí vacío, porque los dos añadieron líneas nuevas. Abajo, el cambio de Bruno.

Ese bloque del medio es el que te dice qué ha querido hacer cada uno. Aquí la respuesta es fácil: ninguno quería quitar nada, hay que quedarse con las dos cosas. Edita el fichero, quita las cuatro líneas de marcas y deja esto:

```nginx
    index index.html;

    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "SAMEORIGIN" always;

    location ~* \.(css|js|png|jpg|svg)$ {
        expires 7d;
    }

    location / {
```

Antes de seguir, asegúrate de que no queda ninguna marca. Un `<<<<<<<` olvidado en una configuración de nginx tira la web en el siguiente despliegue:

```bash
grep -nE '^(<<<<<<<|=======|>>>>>>>|\|\|\|\|\|\|\|)' nginx/tienda.conf
git add nginx/tienda.conf
git rebase --continue
```

El `grep` no debe devolver nada. `git add` marca el conflicto como resuelto y `rebase --continue` crea el commit (abre el editor con el mensaje original; guarda y cierra). Si te lías, `git rebase --abort` deja todo como estaba antes del rebase.

```
[detached HEAD b9baf83] Cache de 7 dias para estaticos
 1 file changed, 4 insertions(+)
Successfully rebased and updated refs/heads/feature/cache-estaticos.
```

Ahora la rama de Bruno ha cambiado de historia (su commit tiene otro hash) y el push normal se rechaza. Es una rama suya en la que no trabaja nadie más, así que aquí forzar es correcto, con la versión segura:

```bash
git push
git push --force-with-lease
```

```
 ! [rejected]        feature/cache-estaticos -> feature/cache-estaticos (non-fast-forward)
...
 + ac9c499...b9baf83 feature/cache-estaticos -> feature/cache-estaticos (forced update)
```

Y el merge a `main`, igual que hizo Ana en el paso 7:

```bash
git switch main
git pull -q
git merge --no-ff feature/cache-estaticos -m 'Merge: cache de estaticos (PR de Bruno)'
git push
git push origin --delete feature/cache-estaticos
```

```
Merge made by the 'ort' strategy.
 nginx/tienda.conf | 4 ++++
 1 file changed, 4 insertions(+)
To /tmp/lab-git/remoto/web-tienda.git
   d58c2cb..069c697  main -> main
```

### 9. Deshacer un cambio que ya está en `main`

Ana cambia nginx para que escuche en el 8080 y lo fusiona. En su terminal:

```bash
git pull -q
git switch -c feature/puerto-8080
sed -i 's/listen 80;/listen 8080;/' nginx/tienda.conf
git commit -qam 'Escuchar en 8080'
git switch main
git merge --no-ff feature/puerto-8080 -m 'Merge: puerto 8080 (PR de Ana)'
git push -q
git branch -d feature/puerto-8080
```

Después del despliegue resulta que el balanceador sigue mandando el tráfico al 80 y la web no responde. Hay que deshacerlo ya. En una rama compartida no se reescribe la historia (`reset` y push forzado), y además el hook no lo dejaría. Se usa `git revert`, que crea un commit nuevo con el cambio contrario:

```bash
git log --oneline --first-parent -4
```

```
fdd26b9 Merge: puerto 8080 (PR de Ana)
069c697 Merge: cache de estaticos (PR de Bruno)
d58c2cb Merge: cabeceras de seguridad (PR de Ana)
d81dbab Comentario de uso en desplegar.sh
```

`--first-parent` enseña solo la línea principal de `main`, una entrada por PR. Es la vista que interesa cuando buscas "qué entró y cuándo". El revert también va por rama, porque a `main` solo se entra con merge (en GitHub, el botón "Revert" de una PR hace exactamente esto: crea una rama y abre otra PR):

```bash
git switch -c revert/puerto-8080
git revert -m 1 --no-edit fdd26b9
git switch main
git merge --no-ff revert/puerto-8080 -m 'Merge: deshacer el cambio a 8080'
git push
git branch -d revert/puerto-8080
grep listen nginx/tienda.conf
```

```
[revert/puerto-8080 885a180] Revert "Merge: puerto 8080 (PR de Ana)"
 Date: Thu Dec 17 16:01:35 2026 +0100
 1 file changed, 1 insertion(+), 1 deletion(-)
Merge made by the 'ort' strategy.
 nginx/tienda.conf | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)
To /tmp/lab-git/remoto/web-tienda.git
   fdd26b9..c150389  main -> main
Deleted branch revert/puerto-8080 (was 885a180).
    listen 80;
```

Un commit de merge tiene dos padres, y para revertirlo hay que decirle a Git respecto a cuál: `-m 1` significa "deja las cosas como estaban en el primer padre", que es `main` antes del merge. Sin `-m`, Git da error con un merge.

### 10. Comprobar el resultado

```bash
git -C /tmp/lab-git/ana log --oneline --graph -12
```

```
*   c150389 Merge: deshacer el cambio a 8080
|\  
| * 885a180 Revert "Merge: puerto 8080 (PR de Ana)"
|/  
*   fdd26b9 Merge: puerto 8080 (PR de Ana)
|\  
| * cfecd11 Escuchar en 8080
|/  
*   069c697 Merge: cache de estaticos (PR de Bruno)
|\  
| * b9baf83 Cache de 7 dias para estaticos
|/  
*   d58c2cb Merge: cabeceras de seguridad (PR de Ana)
|\  
| * dda33b2 Cabeceras de seguridad en nginx
|/  
* d81dbab Comentario de uso en desplegar.sh
* 377eb05 README: como desplegar
* 7fe76fd Añadir www al server_name
* 3a80cce No copiar .git al servidor
```

Abajo, la época en la que todo se subía directamente a `main`. Arriba, cada cambio entra por su rama, con un merge que lo identifica, y la reversión queda en la historia con el mismo formato. Es fácil de leer y de auditar: se sabe quién metió cada cosa, y se puede deshacer una PR entera con un solo revert.

Desde la carpeta del lab:

```bash
./scripts/comprobar.sh
```

```
OK     hook pre-receive instalado y ejecutable
OK     el commit de Ana (www) esta en main
OK     el commit de Bruno (--exclude) en main
OK     cabeceras de seguridad en main
OK     cache de estaticos en main
OK     nginx vuelve a escuchar en el 80
OK     sin marcas de conflicto en main
OK     el ultimo commit de main es un merge
OK     ramas de feature borradas del remoto

todo correcto
```

Si tienes nginx instalado, puedes comprobar también que la configuración final es válida. El fichero es un bloque `server` suelto, así que hay que meterlo en un `nginx.conf` mínimo:

```bash
mkdir -p /tmp/ngx
git -C /tmp/lab-git/remoto/web-tienda.git show main:nginx/tienda.conf > /tmp/ngx/tienda.conf
printf 'events {}\nhttp {\n include /tmp/ngx/tienda.conf;\n}\npid /tmp/ngx/n.pid;\nerror_log /tmp/ngx/e.log;\n' > /tmp/ngx/nginx.conf
nginx -t -c /tmp/ngx/nginx.conf
```

```
nginx: the configuration file /tmp/ngx/nginx.conf syntax is ok
nginx: configuration file /tmp/ngx/nginx.conf test is successful
```

Esto es justo lo que debería hacer un pipeline de CI en cada PR antes de dejar fusionarla. Es el reto 3.

## Retos

1. Repite el paso 8 con `git merge origin/main` en lugar de `git rebase origin/main`. Compara cómo queda el grafo y fíjate en qué es `HEAD` en las marcas del conflicto.
2. Crea una rama con tres commits pequeños ("wip", "arreglo", "otro arreglo") y júntalos en uno antes del merge con `git rebase -i origin/main`. Investiga qué hace el botón "Squash and merge" de GitHub y en qué se diferencia.
3. Sube `web-tienda` a un repositorio tuyo de GitHub (público, para poder usar las reglas de protección con la cuenta gratuita), configura un ruleset para `main` y escribe un workflow de GitHub Actions que ejecute `nginx -t` en cada pull request. Usa la plantilla de `ejemplo-github/`.
4. Amplía el hook para que rechace cualquier push que contenga un fichero `.env` o una línea que empiece por `password=`.

## Problemas típicos

| Síntoma | Causa probable |
|---|---|
| `error: cannot pull with rebase: You have unstaged changes` | Tienes cambios sin commit. Haz commit o `git stash`, y después `git stash pop`. |
| Después de resolver, `rebase --continue` dice que sigue habiendo conflictos | Falta `git add` del fichero, o quedan marcas. Repite el `grep` del paso 8. |
| El hook no hace nada | Falta `chmod +x`, o lo has copiado al clon de Ana en vez de al bare (`/tmp/lab-git/remoto/web-tienda.git/hooks/`). |
| `fatal: You are not currently on a branch` al hacer push en mitad de un rebase | El rebase no ha terminado. `git status` te dice en qué punto está. |
| Los hashes no coinciden con los del README | Normal: dependen de la fecha, del autor y de si firmas los commits. |

## Limpiar

```bash
./scripts/limpiar.sh
rm -rf /tmp/ngx
```

```
borrado /tmp/lab-git
```

No queda nada más. El lab no toca tu configuración global de Git ni sale a la red.
