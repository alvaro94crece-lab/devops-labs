"""API de pedidos de la tienda (versión corregida en el lab de DevSecOps).

Cada cambio respecto a la versión heredada lleva un comentario con el
hallazgo que lo motivó, para poder seguir el lab con el diff delante.
"""
import re
import sqlite3
# subprocess solo se usa en informe(), sin shell y con el argumento validado.
# El "nosec" lleva el código de la regla: así solo se silencia esa y no todas.
import subprocess  # nosec B404

import requests
import yaml
from flask import Flask, abort, jsonify, request
from werkzeug.security import generate_password_hash

import config

app = Flask(__name__)

MES_VALIDO = re.compile(r"^\d{4}-(0[1-9]|1[0-2])$")


def conectar():
    return sqlite3.connect(config.RUTA_SQLITE)


@app.route("/salud")
def salud():
    # Para el HEALTHCHECK del Dockerfile. No toca la base de datos a propósito:
    # si la base de datos cae, reiniciar la API no lo arregla.
    return "ok"


@app.route("/pedidos")
def pedidos_de_cliente():
    cliente = request.args.get("cliente", "")
    cur = conectar().cursor()
    # B608: consulta parametrizada. El driver manda el valor aparte del SQL,
    # así que una comilla en "cliente" es solo un carácter más.
    cur.execute("SELECT id, total, estado FROM pedidos WHERE cliente = ?", (cliente,))
    return jsonify(cur.fetchall())


@app.route("/informe")
def informe():
    mes = request.args.get("mes", "2026-12")
    # B602: primero se valida que el mes tiene la forma esperada...
    if not MES_VALIDO.match(mes):
        abort(400, "mes con formato AAAA-MM")
    # ...y después se lanza el script sin shell, con los argumentos en lista.
    # Sin shell no hay ; ni $( ) que interpretar.
    # Revisado: lista fija, sin shell y con el mes validado arriba.
    resultado = subprocess.run(  # nosec B603
        ["./generar_informe.sh", mes],
        capture_output=True, text=True, timeout=60, check=True,
    )
    return resultado.stdout


@app.route("/importar", methods=["POST"])
def importar_catalogo():
    # B506: safe_load solo construye tipos básicos (listas, dicts, cadenas,
    # números). yaml.Loader puede instanciar objetos de Python arbitrarios.
    try:
        catalogo = yaml.safe_load(request.data)
    except yaml.YAMLError:
        abort(400, "YAML no válido")
    if not isinstance(catalogo, list):
        abort(400, "el catálogo tiene que ser una lista")
    return jsonify({"productos": len(catalogo)})


@app.route("/envio/<int:pedido>")
def estado_envio(pedido):
    # B501: se valida el certificado. Si la mensajería usa una CA propia, se
    # le pasa su fichero en CA_MENSAJERIA en vez de desactivar la validación.
    # B113: con timeout, una mensajería colgada no deja colgada la API.
    r = requests.get(
        f"{config.URL_MENSAJERIA}/envios/{pedido}",
        headers={"Authorization": f"Bearer {config.TOKEN_MENSAJERIA}"},
        verify=config.CA_MENSAJERIA or True,
        timeout=10,
    )
    r.raise_for_status()
    return jsonify(r.json())


def hash_password(password):
    # B324: MD5 se calcula a miles de millones por segundo en una GPU. Para
    # contraseñas hace falta un algoritmo lento y con sal; Werkzeug usa scrypt.
    return generate_password_hash(password)


if __name__ == "__main__":
    # B201 y B104: el servidor de desarrollo solo en local y sin depurador.
    # En el contenedor la API la sirve gunicorn (ver Dockerfile).
    app.run(host="127.0.0.1", port=5000, debug=False)
