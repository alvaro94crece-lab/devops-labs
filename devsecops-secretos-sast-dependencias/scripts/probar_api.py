#!/usr/bin/env python3
"""probar_api.py - comprueba que la API corregida sigue funcionando y que
los ataques del lab ya no pasan.

Uso (con las dependencias de la API instaladas, ver paso 7 del README):
    python3 scripts/probar_api.py trabajo/app-pedidos

Usa el cliente de pruebas de Flask: no levanta ningún servidor ni abre
puertos. Crea una base de datos SQLite temporal con dos pedidos.
Sale con código 1 si alguna comprobación falla.

Autor: Alvaro Blanco Garay
"""
import os
import sqlite3
import sys
import tempfile

if len(sys.argv) != 2:
    sys.exit("uso: probar_api.py RUTA_DEL_REPO")

# Valores de mentira para las variables obligatorias de config.py.
os.environ.setdefault("DATABASE_URL", "sqlite:///no-se-usa")
os.environ.setdefault("TOKEN_MENSAJERIA", "token-de-prueba")
tmp = tempfile.mkdtemp()
os.environ["RUTA_SQLITE"] = os.path.join(tmp, "pedidos.db")

con = sqlite3.connect(os.environ["RUTA_SQLITE"])
con.execute("CREATE TABLE pedidos (id, total, estado, cliente)")
con.executemany(
    "INSERT INTO pedidos VALUES (?, ?, ?, ?)",
    [(1, 30.5, "enviado", "ana"), (2, 12.0, "pendiente", "luis")],
)
con.commit()

sys.path.insert(0, os.path.abspath(sys.argv[1]))
import app  # noqa: E402  (hay que importarlo después de preparar el entorno)

cliente = app.app.test_client()
fallos = 0


def comprobar(descripcion, obtenido, esperado):
    global fallos
    ok = obtenido == esperado
    fallos += not ok
    print(f"{'OK   ' if ok else 'FALLA'} {descripcion}: {obtenido!r}")


comprobar("pedidos de ana",
          cliente.get("/pedidos?cliente=ana").json, [[1, 30.5, "enviado"]])
# La inyección clásica: con la consulta pegada devolvería TODOS los pedidos.
comprobar("cliente=x' OR '1'='1 (inyección SQL)",
          cliente.get("/pedidos?cliente=x' OR '1'='1").json, [])
comprobar("mes=2026-12;id (inyección de comandos)",
          cliente.get("/informe?mes=2026-12;id").status_code, 400)
# Una etiqueta de PyYAML que con yaml.Loader construiría un objeto Python.
comprobar("YAML con etiqueta !!python/object",
          cliente.post("/importar", data="!!python/object/apply:os.getcwd []").status_code, 400)
comprobar("YAML normal",
          cliente.post("/importar", data="- camiseta\n- taza\n").json, {"productos": 2})
comprobar("/salud", cliente.get("/salud").data, b"ok")
comprobar("hash de contraseña con scrypt",
          app.hash_password("x").startswith("scrypt:"), True)

sys.exit(1 if fallos else 0)
