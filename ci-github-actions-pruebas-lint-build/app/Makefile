# Makefile - las mismas ordenes en local y en el pipeline
#
# El workflow de GitHub Actions solo llama a estos objetivos. Si algo falla en
# CI, "make lint" o "make test" en tu maquina deberia fallar igual.
#
# Autor: Alvaro Blanco Garay

PYTHON  ?= python3
IMAGEN  ?= precios
ETIQUETA ?= dev
# Imagen base. En CI es la oficial; en local se puede cambiar por otra
BASE    ?= python:3.12-slim-bookworm

.PHONY: instalar lint formato test build humo ci limpiar

instalar:
	$(PYTHON) -m pip install --upgrade pip
	$(PYTHON) -m pip install -r requirements-dev.txt -e .

lint:
	ruff check .
	ruff format --check .

# Arregla lo que ruff sabe arreglar solo. No se usa en CI: alli solo se mira
formato:
	ruff check --fix .
	ruff format .

test:
	mkdir -p informes
	$(PYTHON) -m pytest --cov --cov-report=term --cov-report=xml:informes/cobertura.xml \
		--junitxml=informes/tests.xml

build:
	docker build --build-arg BASE=$(BASE) -t $(IMAGEN):$(ETIQUETA) .

# Prueba de humo: arranca la imagen y le pide /salud y un total
humo:
	./humo.sh $(IMAGEN):$(ETIQUETA)

ci: lint test

limpiar:
	rm -rf informes .pytest_cache .ruff_cache .coverage *.egg-info
