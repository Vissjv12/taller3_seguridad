#!/bin/bash
# =====================================================================
#  PC 1: cifrado en reposo del buzón con LUKS (opcional, requiere root).
#  Crea una imagen cifrada y la monta en buzones-cifrado/; el correo se
#  levanta con el override docker-compose.cifrado.yml.
#
#  Uso: sudo scripts/cifrar-buzones.sh crear [tamaño]
#       sudo scripts/cifrar-buzones.sh abrir
#       sudo scripts/cifrar-buzones.sh cerrar
#       sudo scripts/cifrar-buzones.sh migrar
#       sudo scripts/cifrar-buzones.sh estado
#
#  Protege ante robo del disco, copias del volumen o backups. Con el
#  volumen montado, root puede leer el buzón (no es cifrado extremo a extremo).
# =====================================================================
set -euo pipefail
cd "$(dirname "$0")/.."

IMG=buzones.img
MNT=buzones-cifrado
MAP=taller3-buzones
VOL=taller3-correo_buzones

root() { [ "$(id -u)" -eq 0 ] || { echo "Ejecutar con sudo"; exit 1; }; }
need() { command -v "$1" >/dev/null || { echo "Falta $1: sudo apt install cryptsetup-bin"; exit 1; }; }

case "${1:-estado}" in
  crear)
    root; need cryptsetup; need mkfs.ext4
    [ -e "$IMG" ] && { echo "Ya existe $IMG"; exit 1; }
    SZ=${2:-2G}
    echo "== Creando $IMG ($SZ) y formateando LUKS2"
    truncate -s "$SZ" "$IMG"
    chmod 600 "$IMG"
    cryptsetup luksFormat --type luks2 "$IMG"
    cryptsetup open "$IMG" "$MAP"
    mkfs.ext4 "/dev/mapper/$MAP"
    mkdir -p "$MNT"
    mount "/dev/mapper/$MAP" "$MNT"
    chown 5000:5000 "$MNT"; chmod 0770 "$MNT"
    echo "Listo. Migren los buzones actuales: sudo $0 migrar"
    ;;

  abrir)
    root; need cryptsetup
    [ -e "$IMG" ] || { echo "No existe $IMG"; exit 1; }
    mkdir -p "$MNT"
    cryptsetup open "$IMG" "$MAP"
    mount "/dev/mapper/$MAP" "$MNT"
    echo "Abierto en $MNT"
    ;;

  cerrar)
    root
    umount "$MNT" 2>/dev/null || true
    cryptsetup close "$MAP" 2>/dev/null || true
    echo "Cerrado"
    ;;

  migrar)
    root
    mountpoint -q "$MNT" || { echo "Ábranlo primero: sudo $0 abrir"; exit 1; }
    docker compose stop mail >/dev/null 2>&1 || true
    echo "== Copiando buzones actuales ($VOL) a $MNT"
    docker run --rm -v "$VOL":/from -v "$PWD/$MNT":/to debian:12-slim \
      sh -c 'cp -a /from/. /to/ && chown -R 5000:5000 /to'
    echo "Copiado. Levanten con:"
    echo "  export COMPOSE_FILE=docker-compose.yml:docker-compose.cifrado.yml"
    echo "  scripts/iniciar.sh"
    ;;

  estado)
    if mountpoint -q "$MNT"; then echo "Cifrado: ABIERTO en $MNT"; else echo "Cifrado: cerrado"; fi
    [ -e "$IMG" ] && ls -lh "$IMG"
    ;;

  *) sed -n '3,15p' "$0"; exit 2 ;;
esac
