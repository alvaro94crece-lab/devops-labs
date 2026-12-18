# Imagen de la API de existencias
#
#   docker build --build-arg VERSION=1.0.0 -t existencias:1.0.0 .
#
# Autor: Alvaro Blanco Garay

# ---- Etapa 1: compilar. Nada de aqui llega a produccion salvo el binario ----
FROM golang:1.26-bookworm AS build
WORKDIR /src

# Primero solo las dependencias: esta capa se reutiliza mientras no cambie
# go.mod, aunque cambie el codigo. Cuando haya go.sum, se añade aqui.
COPY go.mod ./
RUN go mod download

# Ahora el codigo. Se nombra lo que hace falta en vez de "COPY . ."
COPY *.go existencias.json ./
RUN go vet ./... && go test ./...

# VERSION va lo mas abajo posible: al cambiar invalida todo lo que tiene detras
ARG VERSION=dev
# CGO_ENABLED=0: binario estatico, sin depender de la libc del sistema
# -trimpath quita las rutas de esta maquina; -s -w, la informacion de depuracion
RUN CGO_ENABLED=0 go build -trimpath \
    -ldflags="-s -w -X main.version=${VERSION}" -o /salida/api .

# ---- Etapa 2: lo que se despliega ----
FROM scratch
COPY --from=build /salida/api /api

# En scratch no hay /etc/passwd, asi que el usuario se pone por numero
USER 65532:65532
EXPOSE 8080
HEALTHCHECK --interval=10s --timeout=3s --start-period=2s CMD ["/api", "-salud"]

# Forma exec (con corchetes): la API es el PID 1 y recibe ella el SIGTERM
ENTRYPOINT ["/api"]
