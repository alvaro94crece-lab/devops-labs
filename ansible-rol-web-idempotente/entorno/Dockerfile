# Imagen de los "servidores" del lab: Ubuntu 24.04 con SSH, Python y sudo.
# No es una imagen para producción. Imita una VM recién entregada por el
# proveedor: un usuario admin con clave pública y sudo sin contraseña, que es
# lo que suele necesitar Ansible para entrar y hacerse root.
#
# Autor: Alvaro Blanco Garay

FROM ubuntu:24.04

# python3 hace falta en el servidor: Ansible copia allí sus módulos (en Python)
# y los ejecuta. Sin python3 solo funcionan los módulos raw y script.
RUN apt-get update \
 && apt-get install -y --no-install-recommends openssh-server python3 sudo ca-certificates curl \
 && rm -rf /var/lib/apt/lists/*

RUN useradd -m -s /bin/bash admin \
 && echo 'admin ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/admin \
 && chmod 440 /etc/sudoers.d/admin \
 && install -d -m 700 -o admin -g admin /home/admin/.ssh \
 && mkdir -p /run/sshd \
 && sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication no/' /etc/ssh/sshd_config \
 && sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin no/' /etc/ssh/sshd_config

# La clave la genera scripts/preparar_entorno.sh antes de construir. La
# carpeta .ssh se crea antes con 700: sshd rechaza la clave si los permisos
# son más abiertos (o si la carpeta no tiene el permiso x para el dueño).
COPY --chown=admin:admin --chmod=600 claves/id_lab.pub /home/admin/.ssh/authorized_keys

EXPOSE 22 80
CMD ["/usr/sbin/sshd", "-D", "-e"]
