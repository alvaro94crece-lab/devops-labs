"""API de pedidos de la tienda.

    GET  /salud     consulta la base de datos: 200 si responde, 503 si no
    GET  /pedidos   lista de pedidos
    POST /pedidos   {"sku": "CAM-001", "unidades": 2}

La conexion se configura con las variables estandar de PostgreSQL (PGHOST,
PGUSER, PGDATABASE...). La contrasena llega en PGPASSWORD o, mejor, en un
fichero cuya ruta se indica en PGPASSWORD_FILE.

Autor: Alvaro Blanco Garay
"""

import json
import os
import signal
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import psycopg


def conectar():
    """Una conexion por peticion: si la base se reinicia, la siguiente ya va."""
    opciones = {"connect_timeout": 3}
    fichero = os.environ.get("PGPASSWORD_FILE")
    if fichero:
        opciones["password"] = Path(fichero).read_text(encoding="utf-8").strip()
    return psycopg.connect(**opciones)


class Api(BaseHTTPRequestHandler):
    def responder(self, codigo, cuerpo):
        datos = json.dumps(cuerpo, ensure_ascii=False).encode() + b"\n"
        self.send_response(codigo)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(datos)))
        self.end_headers()
        self.wfile.write(datos)

    def do_GET(self):
        try:
            if self.path == "/salud":
                with conectar() as con:
                    con.execute("SELECT 1")
                self.responder(200, {"estado": "ok"})
            elif self.path == "/pedidos":
                with conectar() as con:
                    filas = con.execute(
                        "SELECT id, sku, unidades FROM pedidos ORDER BY id"
                    ).fetchall()
                self.responder(
                    200, [{"id": i, "sku": s, "unidades": u} for i, s, u in filas]
                )
            else:
                self.responder(404, {"error": "no existe"})
        except psycopg.OperationalError as error:
            self.sin_base(error)

    def do_POST(self):
        if self.path != "/pedidos":
            self.responder(404, {"error": "no existe"})
            return
        try:
            largo = int(self.headers.get("Content-Length", 0))
            pedido = json.loads(self.rfile.read(largo))
            sku, unidades = str(pedido["sku"]), int(pedido["unidades"])
        except (ValueError, KeyError, TypeError):
            self.responder(400, {"error": "hacen falta sku y unidades"})
            return
        try:
            with conectar() as con:
                # Los valores van aparte de la consulta: asi no hay inyeccion SQL
                fila = con.execute(
                    "INSERT INTO pedidos (sku, unidades) VALUES (%s, %s) RETURNING id",
                    (sku, unidades),
                ).fetchone()
            self.responder(201, {"id": fila[0]})
        except (psycopg.IntegrityError, psycopg.DataError):
            self.responder(400, {"error": "la base rechaza esos datos"})
        except psycopg.OperationalError as error:
            self.sin_base(error)

    def sin_base(self, error):
        # El detalle va al log, no al cliente
        print(f"base de datos no disponible: {error}", file=sys.stderr, flush=True)
        self.responder(503, {"error": "base de datos no disponible"})

    def log_message(self, formato, *args):
        if self.path != "/salud":
            print(f"{self.command} {self.path} {args[1]}", flush=True)


def main():
    # docker stop manda SIGTERM; sin esto Python, como PID 1, lo ignoraria
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    try:
        conectar().close()
    except (psycopg.OperationalError, OSError) as error:
        sys.exit(f"no puedo conectar con la base de datos: {error}")
    print("escuchando en :8080", flush=True)
    ThreadingHTTPServer(("", 8080), Api).serve_forever()


if __name__ == "__main__":
    main()
