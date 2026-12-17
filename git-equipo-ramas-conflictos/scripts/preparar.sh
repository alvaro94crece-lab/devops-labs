#!/usr/bin/env bash
#
# preparar.sh - monta el "GitHub" local y los dos puestos del lab
#
# Crea en /tmp/lab-git:
#   remoto/web-tienda.git   repositorio bare que hace de GitHub
#   ana/                    clon de Ana, con su nombre y correo
#   bruno/                  clon de Bruno, con su nombre y correo
#
# El repositorio arranca con tres commits con fecha fija, para que los
# hashes iniciales salgan iguales que en el README.
#
#   ./scripts/preparar.sh
#
# Autor: Alvaro Blanco Garay

set -euo pipefail

LAB=/tmp/lab-git

if [[ -e $LAB ]]; then
    echo "$LAB ya existe. Borralo antes con ./scripts/limpiar.sh" >&2
    exit 1
fi

mkdir -p "$LAB/remoto"
git init -q --bare -b main "$LAB/remoto/web-tienda.git"

# Historia inicial, hecha en un directorio temporal y subida al remoto
tmp=$(mktemp -d)
git init -q -b main "$tmp"
cd "$tmp"
git config user.name "Ana Ejemplo"
git config user.email "ana@example.com"

commit_fijo() {
    # commit_fijo "fecha" "mensaje"
    GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git commit -q -m "$2"
}

cat > README.md <<'FIN'
# web-tienda

Configuracion de nginx y script de despliegue de la web de la tienda.
FIN
git add README.md
commit_fijo "2026-12-01T09:00:00+01:00" "Primer commit: README"

mkdir -p nginx
cat > nginx/tienda.conf <<'FIN'
# tienda.conf - web de la tienda
server {
    listen 80;
    server_name tienda.example.com;

    root /var/www/tienda;
    index index.html;

    location / {
        try_files $uri $uri/ =404;
    }
}
FIN
git add nginx/tienda.conf
commit_fijo "2026-12-01T09:30:00+01:00" "Configuracion de nginx para la tienda"

cat > desplegar.sh <<'FIN'
#!/usr/bin/env bash
# desplegar.sh - copia la web al servidor y recarga nginx
set -euo pipefail
SERVIDOR=web1.example.com
rsync -a --delete web/ "$SERVIDOR:/var/www/tienda/"
ssh "$SERVIDOR" 'sudo nginx -t && sudo systemctl reload nginx'
FIN
chmod +x desplegar.sh
git add desplegar.sh
commit_fijo "2026-12-02T10:15:00+01:00" "Script de despliegue con rsync"

git remote add origin "$LAB/remoto/web-tienda.git"
git push -q origin main
cd /
rm -rf "$tmp"

# Los dos puestos de trabajo
for persona in ana bruno; do
    git clone -q "$LAB/remoto/web-tienda.git" "$LAB/$persona"
done
git -C "$LAB/ana" config user.name "Ana Ejemplo"
git -C "$LAB/ana" config user.email "ana@example.com"
git -C "$LAB/bruno" config user.name "Bruno Ejemplo"
git -C "$LAB/bruno" config user.email "bruno@example.com"

# Conflictos con tres secciones (lo tuyo, lo suyo y lo que habia antes)
git -C "$LAB/ana" config merge.conflictStyle zdiff3
git -C "$LAB/bruno" config merge.conflictStyle zdiff3

echo "listo:"
echo "  remoto  $LAB/remoto/web-tienda.git"
echo "  ana     $LAB/ana"
echo "  bruno   $LAB/bruno"
