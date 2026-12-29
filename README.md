# devops-labs

Laboratorios de DevOps: contenedores, integración y despliegue continuo, infraestructura como código, gestión de configuración, Kubernetes y monitorización. Cada lab parte de un problema concreto de un equipo pequeño y lo resuelve paso a paso.

## Labs

| Carpeta | De qué va |
|---|---|
| [git-equipo-ramas-conflictos](git-equipo-ramas-conflictos/README.md) | Reproducir un push --force que borra trabajo y recuperarlo con reflog, proteger main con un hook pre-receive, ramas de feature, conflictos con rebase y revertir un merge. Todo en local |
| [dockerfile-imagen-pequena-segura](dockerfile-imagen-pequena-segura/README.md) | Diagnosticar una imagen de 1 GB que corre como root, lleva un token en una capa y no se para bien, y reescribirla con multi-stage, .dockerignore, usuario sin privilegios y healthcheck. Incluye un script que comprueba la imagen y un workflow de ejemplo |
| [compose-api-postgres](compose-api-postgres/README.md) | Un `docker compose down` que deja la tienda sin pedidos: recuperarlos del volumen anónimo y rehacer el montaje con volumen con nombre, healthchecks, secretos, red interna y un usuario de base de datos limitado. Incluye migraciones y copias que se prueban restaurándolas |
| [ci-github-actions-pruebas-lint-build](ci-github-actions-pruebas-lint-build/README.md) | Un pipeline en verde con siete tests fallando: por qué (`\|\| true`, `continue-on-error`), dos agujeros de seguridad del workflow (`pull_request_target` e inyección por el título de la PR) revisados con actionlint y zizmor, y un workflow nuevo con lint, matriz de Python, cobertura mínima, imagen con prueba de humo, publicación solo desde main y regla que protege main |
| [ansible-rol-web-idempotente](ansible-rol-web-idempotente/README.md) | Un script de montaje que a la segunda ejecución deja nginx sin arrancar: pasarlo a Ansible tal cual para ver por qué no basta, y rehacerlo como rol idempotente con plantillas, handlers, variables por grupo y por servidor, la clave cifrada con Vault, detección de cambios a mano con `--check --diff` y despliegue de uno en uno que se para al primer fallo. Dos servidores en contenedores con SSH |
| [devsecops-secretos-sast-dependencias](devsecops-secretos-sast-dependencias/README.md) | La API de pedidos ante el cuestionario de seguridad de un cliente: claves de AWS que se "quitaron" pero siguen en el historial (detect-secrets por commit, rotación y `git filter-repo`), baseline y hook pre-commit, SAST con bandit y `nosec` justificados, reglas propias de semgrep con tests, dependencias con pip-audit y lock completo, Dockerfile con checkov y un workflow que lo junta todo. Sin Docker ni cuenta |
