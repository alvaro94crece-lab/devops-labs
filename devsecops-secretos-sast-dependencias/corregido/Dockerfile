# Versión fija de la imagen base: "latest" cambia sin avisar y el escaneo de
# hoy no vale para la imagen de mañana. En producción, mejor aún fijarla por
# digest (python:3.13-slim@sha256:...).
FROM python:3.13-slim

WORKDIR /app

# Primero solo las dependencias, para que esta capa se reutilice mientras
# requirements.txt no cambie. --no-cache-dir: la caché de pip no va a la imagen.
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# COPY y no ADD: ADD también descarga URLs y descomprime tar, y eso no se
# quiere por accidente. Solo los ficheros de la aplicación.
COPY app.py config.py ./

# Usuario sin privilegios. Si alguien consigue ejecutar código en la API,
# no es root dentro del contenedor.
RUN useradd --system --uid 10001 --no-create-home api
USER api

EXPOSE 5000

# Sin curl en la imagen slim: la comprobación se hace con el propio Python.
HEALTHCHECK --interval=30s --timeout=3s --retries=3 \
  CMD ["python", "-c", "import urllib.request,sys; urllib.request.urlopen('http://127.0.0.1:5000/salud', timeout=2)"]

# Forma exec (lista): gunicorn es el PID 1 y recibe el SIGTERM de docker stop.
CMD ["gunicorn", "--bind", "0.0.0.0:5000", "--workers", "2", "app:app"]
