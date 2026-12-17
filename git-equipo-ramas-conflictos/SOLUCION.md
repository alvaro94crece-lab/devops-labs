# Solución: Git en equipo

## 1. ¿Por qué se rechazó el push de Bruno y qué hizo `--force`?

Un push normal solo se acepta si es un fast-forward: la rama del remoto tiene que poder avanzar hasta tu commit sin perder nada, es decir, el commit que hay en el remoto tiene que ser un antepasado del tuyo. El de Bruno no lo era, porque Ana había subido `3128eba` y Bruno no lo tenía. Aceptarlo habría dejado ese commit fuera, y Git se niega (`fetch first`).

`--force` le dice al remoto "pon la rama donde yo diga, me da igual lo que hubiera". El remoto movió `main` al commit de Bruno, y el de Ana se quedó sin ninguna rama que lo apunte. Sigue existiendo un tiempo dentro del repositorio remoto hasta que el recolector de basura lo borre, pero nadie lo ve y no se descarga en ningún clon nuevo. En la práctica, perdido, salvo para quien lo tenga todavía en su máquina. Por eso Ana pudo recuperarlo.

## 2. ¿Por qué `git pull --rebase` borró el commit de Ana de su propio portátil?

Por `--fork-point`, que `git pull --rebase` usa por defecto. Cuando haces rebase contra la rama remota, Git no se limita a mirar en qué commit se separaron las dos ramas: mira también el reflog de `origin/main` en tu máquina, es decir, todos los sitios donde ha estado esa referencia. Si uno de tus commits estuvo alguna vez en `origin/main` y ya no está, Git deduce que alguien lo quitó del remoto a propósito (por ejemplo, con un rebase interactivo en el que lo descartó) y no lo vuelve a aplicar, para no resucitar algo que se eliminó adrede.

Eso es justo lo que pasó: Ana subió `3128eba`, su `origin/main` apuntó a él, y después el `fetch` lo movió al commit de Bruno. Para Git, "el upstream quitó ese commit", así que el rebase lo saltó sin avisar.

Las formas de evitarlo: `git rebase --no-fork-point origin/main`, o hacer merge en vez de rebase. La moraleja real es otra: después de que alguien fuerce un push en una rama compartida, no te fíes de ninguna operación automática, mira el grafo y el reflog antes de seguir. `git reflog` es la red de seguridad: guarda unos 90 días de movimientos de `HEAD` y de las ramas, y casi cualquier "lo he perdido" se arregla desde ahí.

## 3. `--force` frente a `--force-with-lease`

`--force` sobrescribe la rama remota siempre. `--force-with-lease` solo lo hace si la rama remota sigue en el commit que tú tienes apuntado en `origin/rama`, es decir, si nadie ha subido nada desde tu último `fetch`. Si alguien lo ha hecho, se rechaza con `stale info`.

No basta con usarlo siempre por una razón: si haces `git fetch` (o lo hace tu editor en segundo plano, que muchos lo hacen) y después `--force-with-lease`, tu `origin/rama` ya está al día con el trabajo del otro y el push forzado pasa igual, tirando ese trabajo que tú ni has mirado. Para ese caso existe `--force-if-includes`, que además exige que lo que hay en el remoto esté integrado en tu rama local. Aun así, la protección de verdad está en el servidor: en `main` no se fuerza nunca, y eso lo impone una regla (el hook del lab o la protección de ramas de GitHub), no la disciplina de cada uno.

Donde sí es normal forzar es en tu propia rama de feature después de un rebase, como en el paso 8.

## 4. `revert` frente a `reset`, y qué es `-m 1`

`git reset` mueve la rama hacia atrás, como si los commits no hubieran existido. En una rama que solo tienes tú es inofensivo. En una rama compartida obliga a hacer push forzado, y todos los que tenían esos commits se quedan con una historia que ya no coincide con la del remoto: es repetir el paso 2.

`git revert` no borra nada: crea un commit nuevo que aplica el cambio contrario. La historia solo avanza, todo el mundo se actualiza con un `pull` normal y queda registrado qué se deshizo y cuándo. Es lo que se hace en cualquier rama que use más de una persona y en todo lo que ya se haya desplegado.

Un commit de merge tiene dos padres: el `main` de antes del merge (padre 1) y la punta de la rama que se fusionó (padre 2). "Deshacer el merge" puede significar volver a cualquiera de los dos, así que Git obliga a elegir. `-m 1` es "deja el resultado como estaba en el padre 1", o sea, quita todo lo que trajo la rama. Casi siempre es `-m 1`.

Una consecuencia que pilla a mucha gente: si después se arregla el problema en la misma rama y se vuelve a fusionar, Git cree que los commits originales ya están en `main` (lo están, aunque revertidos) y solo trae los nuevos. Hay que "revertir el revert" primero.

## 5. ¿Merge o rebase?

Los dos integran los cambios de una rama en otra. Merge conserva la historia tal como ocurrió y añade un commit que une las dos ramas. Rebase reescribe tus commits como si hubieras empezado a trabajar encima de la versión actual, y deja una historia lineal.

La regla práctica que se usa en casi todos los equipos:

- Rebase para poner al día tu propia rama con `main` antes de pedir el merge (paso 8). El historial de la rama queda limpio y el conflicto lo resuelve quien conoce el cambio.
- Merge (normalmente con `--no-ff` o desde el botón de la PR) para meter la rama en `main`. Queda un punto en la historia por cada PR, fácil de localizar y de revertir.
- Nunca rebase de commits que ya están en una rama compartida, porque cambia sus hashes y el resto del equipo tiene los antiguos.

Hay equipos que prefieren "squash and merge" (toda la PR como un único commit en `main`) o "rebase and merge" (historia lineal sin commits de merge). Son decisiones de equipo y las tres son válidas. Lo que no es válido es que cada uno haga una cosa distinta.
