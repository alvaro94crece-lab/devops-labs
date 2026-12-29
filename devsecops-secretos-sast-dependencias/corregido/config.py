"""Configuración de la API de pedidos (versión corregida)."""
import os

RUTA_SQLITE = os.environ.get("RUTA_SQLITE", "pedidos.db")

# Sin valor por defecto: si falta la variable, la API no arranca y se ve en
# el primer segundo. Un valor por defecto con la contraseña de producción
# hacía que el secreto viviera en el repositorio y en cada copia de la imagen.
DATABASE_URL = os.environ["DATABASE_URL"]

URL_MENSAJERIA = "https://api.mensajeria.example.net/v2"
TOKEN_MENSAJERIA = os.environ["TOKEN_MENSAJERIA"]
# Ruta a la CA de la mensajería si no es una CA pública. Vacío = la del sistema.
CA_MENSAJERIA = os.environ.get("CA_MENSAJERIA", "")

# Las facturas se suben a S3. No hay claves en ningún sitio: boto3 las toma
# del rol de la instancia o del contenedor (cadena de credenciales por
# defecto). En local, de ~/.aws o de las variables AWS_* del entorno.
BUCKET_FACTURAS = "tienda-facturas-example"
