"""API de pedidos de la tienda (versión heredada, con fallos a propósito).

Este fichero es parte de un laboratorio. NO es código para producción:
cada fallo está puesto para que lo encuentren las herramientas de análisis.
"""
import hashlib
import sqlite3
import subprocess

import requests
import yaml
from flask import Flask, jsonify, request

import config

app = Flask(__name__)


def conectar():
    return sqlite3.connect(config.RUTA_SQLITE)


@app.route("/pedidos")
def pedidos_de_cliente():
    cliente = request.args.get("cliente", "")
    cur = conectar().cursor()
    # Consulta construida pegando el texto que manda el usuario.
    cur.execute(f"SELECT id, total, estado FROM pedidos WHERE cliente = '{cliente}'")
    return jsonify(cur.fetchall())


@app.route("/informe")
def informe():
    mes = request.args.get("mes", "2026-12")
    # El informe lo genera un script de shell; el mes va dentro del comando.
    salida = subprocess.check_output(
        "./generar_informe.sh " + mes, shell=True, text=True
    )
    return salida


@app.route("/importar", methods=["POST"])
def importar_catalogo():
    # Los proveedores mandan el catálogo en YAML.
    catalogo = yaml.load(request.data, Loader=yaml.Loader)
    return jsonify({"productos": len(catalogo)})


@app.route("/envio/<int:pedido>")
def estado_envio(pedido):
    # La mensajería usa un certificado que "daba problemas".
    r = requests.get(
        f"{config.URL_MENSAJERIA}/envios/{pedido}",
        headers={"Authorization": f"Bearer {config.TOKEN_MENSAJERIA}"},
        verify=False,
    )
    return jsonify(r.json())


def hash_password(password):
    return hashlib.md5(password.encode()).hexdigest()


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000, debug=True)
