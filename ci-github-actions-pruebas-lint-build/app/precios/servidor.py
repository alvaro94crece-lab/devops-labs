"""Servidor HTTP minimo para usar el calculo desde otros servicios.

GET  /salud  -> {"estado": "ok", "version": "..."}
POST /total  -> recibe {"lineas": [...], "codigo": "..."} y devuelve el total
"""

import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from precios import __version__
from precios.calculo import PrecioError, total_pedido

LIMITE_CUERPO = 64 * 1024


class Manejador(BaseHTTPRequestHandler):
    server_version = "precios"

    def _responder(self, codigo: int, datos: dict) -> None:
        cuerpo = json.dumps(datos).encode()
        self.send_response(codigo)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(cuerpo)))
        self.end_headers()
        self.wfile.write(cuerpo)

    def do_GET(self) -> None:  # noqa: N802 (nombre impuesto por http.server)
        if self.path == "/salud":
            self._responder(200, {"estado": "ok", "version": __version__})
        else:
            self._responder(404, {"error": "no existe"})

    def do_POST(self) -> None:  # noqa: N802
        if self.path != "/total":
            self._responder(404, {"error": "no existe"})
            return
        longitud = int(self.headers.get("Content-Length", 0))
        if longitud > LIMITE_CUERPO:
            self._responder(413, {"error": "pedido demasiado grande"})
            return
        try:
            datos = json.loads(self.rfile.read(longitud))
            resultado = total_pedido(datos["lineas"], datos.get("codigo"))
        except (ValueError, KeyError, TypeError) as exc:
            # PrecioError hereda de ValueError, igual que los fallos de JSON
            mensaje = str(exc) if isinstance(exc, PrecioError) else "peticion mal formada"
            self._responder(400, {"error": mensaje})
            return
        self._responder(200, resultado)

    def log_message(self, formato: str, *args) -> None:
        # Una linea por peticion en la salida estandar, que es lo que recoge Docker
        print(f"{self.address_string()} {formato % args}", flush=True)


def main() -> None:
    puerto = int(os.environ.get("PUERTO", "8080"))
    servidor = ThreadingHTTPServer(("0.0.0.0", puerto), Manejador)
    print(f"precios {__version__} escuchando en el puerto {puerto}", flush=True)
    servidor.serve_forever()


if __name__ == "__main__":
    main()
