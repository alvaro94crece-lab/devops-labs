"""Configuración de la API de pedidos (versión heredada)."""
import os

RUTA_SQLITE = os.environ.get("RUTA_SQLITE", "pedidos.db")

# Base de datos de producción. "Por si falta la variable".
DATABASE_URL = os.environ.get(
    "DATABASE_URL",
    "postgresql://pedidos:Tienda-2024-pedidos@db-pedidos:5432/pedidos",
)

URL_MENSAJERIA = "https://api.mensajeria.example.net/v2"
TOKEN_MENSAJERIA = os.environ.get("TOKEN_MENSAJERIA", "")

# Las facturas se suben a S3. Las claves ya van por variables de entorno.
AWS_ACCESS_KEY_ID = os.environ.get("AWS_ACCESS_KEY_ID")
AWS_SECRET_ACCESS_KEY = os.environ.get("AWS_SECRET_ACCESS_KEY")
BUCKET_FACTURAS = "tienda-facturas-example"
