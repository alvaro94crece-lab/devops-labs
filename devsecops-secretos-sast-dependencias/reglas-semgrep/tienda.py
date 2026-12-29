# Casos de prueba de reglas-semgrep/tienda.yml.
# "ruleid:" marca una línea que la regla TIENE que detectar; "ok:", una que
# NO debe detectar. semgrep --test falla si no se cumple alguna.
import os

# ruleid: tienda-secreto-con-valor-por-defecto
DATABASE_URL = os.environ.get("DATABASE_URL", "postgresql://u:p@db/x")
# ruleid: tienda-secreto-con-valor-por-defecto
TOKEN = os.getenv("TOKEN_MENSAJERIA", "abc123")
# ok: tienda-secreto-con-valor-por-defecto
TOKEN_VACIO = os.environ.get("TOKEN_MENSAJERIA", "")
# ok: tienda-secreto-con-valor-por-defecto
RUTA = os.environ.get("RUTA_SQLITE", "pedidos.db")
# ok: tienda-secreto-con-valor-por-defecto
URL = os.environ["DATABASE_URL"]


def consultas(cur, cliente):
    # ruleid: tienda-sql-construido-con-texto
    cur.execute(f"SELECT * FROM pedidos WHERE cliente = '{cliente}'")
    # ruleid: tienda-sql-construido-con-texto
    cur.execute("SELECT * FROM pedidos WHERE cliente = '" + cliente + "'")
    # ruleid: tienda-sql-construido-con-texto
    cur.execute("SELECT * FROM pedidos WHERE cliente = '{}'".format(cliente))
    # ok: tienda-sql-construido-con-texto
    cur.execute("SELECT * FROM pedidos WHERE cliente = ?", (cliente,))
    # ok: tienda-sql-construido-con-texto
    cur.execute("SELECT * FROM pedidos " "ORDER BY id")
