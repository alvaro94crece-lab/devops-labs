import json
import threading
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

import pytest

from precios.servidor import Manejador


@pytest.fixture(scope="module")
def url():
    # Puerto 0: el sistema elige uno libre, asi los tests no chocan entre si
    servidor = ThreadingHTTPServer(("127.0.0.1", 0), Manejador)
    hilo = threading.Thread(target=servidor.serve_forever, daemon=True)
    hilo.start()
    yield f"http://127.0.0.1:{servidor.server_address[1]}"
    servidor.shutdown()


def peticion(url, ruta, datos=None):
    cuerpo = None if datos is None else json.dumps(datos).encode()
    try:
        with urllib.request.urlopen(url + ruta, data=cuerpo, timeout=5) as r:
            return r.status, json.loads(r.read())
    except urllib.error.HTTPError as exc:
        return exc.code, json.loads(exc.read())


def test_salud(url):
    codigo, datos = peticion(url, "/salud")
    assert codigo == 200
    assert datos["estado"] == "ok"


def test_total(url):
    codigo, datos = peticion(url, "/total", {"lineas": [{"precio": "12.50", "unidades": 1}]})
    assert codigo == 200
    assert datos["total"] == "15.13"


def test_error_de_negocio_devuelve_400(url):
    codigo, datos = peticion(url, "/total", {"lineas": []})
    assert codigo == 400
    assert "no tiene lineas" in datos["error"]


def test_json_roto_devuelve_400(url):
    req = urllib.request.Request(url + "/total", data=b"{no es json", method="POST")
    with pytest.raises(urllib.error.HTTPError) as exc:
        urllib.request.urlopen(req, timeout=5)
    assert exc.value.code == 400


def test_ruta_desconocida(url):
    assert peticion(url, "/admin")[0] == 404
