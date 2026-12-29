#!/usr/bin/env bash
#
# buscar_secretos_historial.sh - busca secretos en TODOS los commits de un repo
#
# Uso: ./scripts/buscar_secretos_historial.sh RUTA_DEL_REPO
#
# detect-secrets solo mira los ficheros tal como están ahora. Un secreto que
# se borró en un commit posterior sigue en el historial y cualquiera que
# clone el repositorio lo tiene. Este script saca cada commit a una carpeta
# temporal con "git archive", lo analiza con detect-secrets y al final dice,
# para cada secreto distinto, en qué commits aparece.
#
# Es lento en repositorios grandes (analiza el árbol completo de cada
# commit). Para eso están gitleaks o trufflehog, que leen los diffs. Aquí
# interesa ver la idea con una herramienta que ya está instalada.
#
# Sale con código 1 si encuentra algo, para poder usarlo en un pipeline.
#
# Autor: Alvaro Blanco Garay

set -euo pipefail

if [[ $# -ne 1 || ! -d $1/.git ]]; then
    echo "uso: $0 RUTA_DEL_REPO" >&2
    exit 2
fi

repo=$(cd "$1" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# --all: todas las ramas y etiquetas, no solo la actual.
# --reverse: del más antiguo al más nuevo, para que el resumen vaya en orden.
mapfile -t commits < <(git -C "$repo" rev-list --all --reverse)
echo "analizando ${#commits[@]} commits de $repo"

for c in "${commits[@]}"; do
    mkdir "$tmp/$c"
    git -C "$repo" archive "$c" | tar -x -C "$tmp/$c"
    # --all-files: analizar también lo que no está en el índice de Git
    # (la carpeta temporal no es un repositorio).
    # --no-verify: que NO compruebe las claves contra el proveedor. Sin esto,
    # detect-secrets manda las claves de AWS que encuentra a sts.amazonaws.com
    # para ver si funcionan.
    (cd "$tmp/$c" && detect-secrets scan --no-verify --all-files .) > "$tmp/$c.json"
    git -C "$repo" log -1 --format='%h|%ad|%an|%s' --date=short "$c" > "$tmp/$c.info"
done

# El resumen se hace en Python porque hay que cruzar JSON de varios commits.
python3 - "$tmp" "${commits[@]}" <<'PY'
import json
import sys

tmp, commits = sys.argv[1], sys.argv[2:]
vistos = {}  # hashed_secret -> datos del primer hallazgo y lista de commits
ultimo = None

for c in commits:
    with open(f"{tmp}/{c}.info") as f:
        corto, fecha, autor, asunto = f.read().strip().split("|", 3)
    ultimo = corto
    with open(f"{tmp}/{c}.json") as f:
        resultados = json.load(f)["results"]
    for fichero, hallazgos in resultados.items():
        for h in hallazgos:
            clave = h["hashed_secret"]
            if clave not in vistos:
                vistos[clave] = {
                    "tipo": h["type"],
                    "donde": f"{fichero}:{h['line_number']}",
                    "primero": f"{corto} {fecha} {autor} \"{asunto}\"",
                    "commits": [],
                }
            if corto not in vistos[clave]["commits"]:
                vistos[clave]["commits"].append(corto)

if not vistos:
    print("ningún secreto en el historial")
    sys.exit(0)

print(f"secretos distintos en el historial: {len(vistos)}\n")
for clave, v in vistos.items():
    print(f"- {v['tipo']} en {v['donde']} (sha1 {clave[:10]})")
    print(f"    aparece por primera vez: {v['primero']}")
    print(f"    presente en los commits: {' '.join(v['commits'])}")
    sigue = v["commits"][-1] == ultimo
    print("    en el último commit: " + ("SÍ" if sigue else "no (borrado, pero sigue en el historial)"))
sys.exit(1)
PY
