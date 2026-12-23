# Imagen del servicio de precios. Se construye en el job "imagen" del pipeline.
#
# Autor: Alvaro Blanco Garay

ARG BASE=python:3.12-slim-bookworm
FROM ${BASE}

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app

# Primero solo lo necesario para instalar; los tests no entran en la imagen
COPY pyproject.toml ./
COPY precios ./precios
RUN python3 -m pip install . \
    && useradd --system --uid 10001 --no-create-home precios

USER 10001
EXPOSE 8080

HEALTHCHECK --interval=5s --timeout=3s --start-period=5s --retries=3 \
    CMD ["python3", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/salud', timeout=2)"]

CMD ["python3", "-m", "precios.servidor"]
