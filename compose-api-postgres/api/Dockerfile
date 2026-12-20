# Autor: Alvaro Blanco Garay
FROM python:3.12-slim-bookworm
WORKDIR /app
# Las dependencias cambian poco: van antes que el codigo para usar la cache
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py .
USER 10001:10001
EXPOSE 8080
CMD ["python", "-u", "app.py"]
