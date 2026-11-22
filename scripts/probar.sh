#!/bin/bash
# =====================================================================
#  Pruebas positivas y negativas del Taller 3 (series A, B, C y D).
#  Ejecutar desde el PC 2 (su IP es la única autorizada en el puerto 25).
#  Requisitos: openssl, netcat-openbsd (nc), y certs/ca.crt del repositorio.
#
#  Uso:
#    scripts/probar.sh                  -> solo pruebas sin credenciales
#    LAB_USER=ana@lab.test scripts/probar.sh   -> pide la contraseña y
#                                          agrega las pruebas autenticadas
#  Salida: evidencias/pruebas-FECHA/ (salida cruda de cada prueba)
#          evidencias/pruebas-FECHA/reporte.html (tabla para el informe)
# =====================================================================
set -uo pipefail
umask 077          # las evidencias quedan solo para quien ejecuta
cd "$(dirname "$0")/.."

HOST=${HOST:-mail.lab.test}
CA=${CA:-certs/ca.crt}
TS=$(date +%Y%m%d-%H%M%S)
OUT=evidencias/pruebas-$TS
mkdir -p "$OUT"; chmod 700 "$OUT"

[ -f "$CA" ] || { echo "No encuentro $CA"; exit 1; }
command -v nc >/dev/null || { echo "Instala netcat-openbsd (nc)"; exit 1; }

LAB_USER=${LAB_USER:-}
LAB_PASS=${LAB_PASS:-}
if [ -n "$LAB_USER" ] && [ -z "$LAB_PASS" ]; then
  read -r -s -p "Contraseña de $LAB_USER: " LAB_PASS; echo
fi
if [ -n "$LAB_USER" ]; then
  command -v perl >/dev/null || { echo "Instala perl (hace falta para ocultar credenciales)"; exit 1; }
fi

VERDE=$'\e[32m'; ROJO=$'\e[31m'; GRIS=$'\e[90m'; NORMAL=$'\e[0m'
TOTAL=0; OK=0
FILAS=""

html_esc() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

# registrar ID "descripción" "esperado" exito(0/1) archivo "línea de evidencia"
registrar() {
  local id=$1 desc=$2 esperado=$3 exito=$4 archivo=$5 linea=$6
  TOTAL=$((TOTAL+1))
  if [ "$exito" -eq 0 ]; then
    OK=$((OK+1)); estado="PASA"; color=$VERDE; clase=ok
  else
    estado="FALLA"; color=$ROJO; clase=ko
  fi
  printf '%s[%s]%s %-4s %s\n' "$color" "$estado" "$NORMAL" "$id" "$desc"
  printf '       %sevidencia: %s%s\n' "$GRIS" "$linea" "$NORMAL"
  FILAS+="<tr class=\"$clase\"><td>$id</td><td>$(echo "$desc" | html_esc)</td><td>$(echo "$esperado" | html_esc)</td><td><b>$estado</b></td><td><code>$(echo "$linea" | html_esc)</code><br><small>$(basename "$archivo")</small></td></tr>"
}

# Comprueba que el archivo contiene el patrón (exito=0) y devuelve la línea
buscar() { grep -m1 -E "$2" "$1"; }

# --- Ayudantes de conexión ------------------------------------------------
tls_info() {  # tls_info puerto [opciones extra de s_client...]
  local puerto=$1; shift
  local starttls=()
  [ "$puerto" = 587 ] && starttls=(-starttls smtp)
  timeout 15 openssl s_client "${starttls[@]}" -connect "$HOST:$puerto" \
    -servername "$HOST" -brief "$@" </dev/null 2>&1
}

smtp_claro() {  # comandos SMTP sin TLS por el 587
  { sleep 1; for c in "$@"; do printf '%s\r\n' "$c"; sleep 1; done; } \
    | timeout 20 nc -w 5 "$HOST" 587 2>&1
}

smtp25() {  # comandos SMTP en claro por el 25 (como otro servidor de Internet)
  { sleep 1; for c in "$@"; do printf '%s\r\n' "$c"; sleep 1; done; } \
    | timeout 40 nc -w 8 "$HOST" 25 2>&1
}

smtp_tls() {  # comandos SMTP dentro de STARTTLS (con validación completa)
  { sleep 2; for c in "$@"; do printf '%s\r\n' "$c"; sleep 1; done; } \
    | timeout 30 openssl s_client -starttls smtp -connect "$HOST:587" \
        -servername "$HOST" -CAfile "$CA" -verify_hostname "$HOST" \
        -verify_return_error -quiet 2>&1
}

imap_tls() {
  { sleep 2; for c in "$@"; do printf '%s\r\n' "$c"; sleep 4; done; } \
    | timeout 40 openssl s_client -connect "$HOST:993" \
        -servername "$HOST" -CAfile "$CA" -verify_hostname "$HOST" \
        -verify_return_error -quiet 2>&1
}

echo "== Pruebas contra $HOST  ($(date))"
echo

# ===== Bloque A: TLS y validación =======================================
for p in 587 993; do
  f=$OUT/A-tls-valido-$p.txt
  tls_info $p -CAfile "$CA" -verify_hostname "$HOST" -verify_return_error > "$f"
  buscar "$f" "Verification: OK" >/dev/null; e=$?
  v=$(grep -m1 "Protocol version" "$f"); s=$(grep -m1 "Ciphersuite" "$f")
  registrar "A$p" "TLS en $p con certificado de la CA del laboratorio" \
    "Verification: OK" $e "$f" "$v | $s"
done

f=$OUT/A-cert-no-confiable.txt
tls_info 587 -no-CAfile -no-CApath -no-CAstore -verify_return_error > "$f"
! grep -q "Verification: OK" "$f"; e=$?
registrar "A3" "Rechazo de certificado sin CA de confianza" \
  "error de verificación" $e "$f" "$(grep -m1 -iE 'verify error|verification error|unable' "$f")"

f=$OUT/A-nombre-incorrecto.txt
tls_info 993 -CAfile "$CA" -verify_hostname otro.lab.test -verify_return_error > "$f"
! grep -q "Verification: OK" "$f"; e=$?
registrar "A4" "Rechazo si el nombre no coincide con el SAN" \
  "hostname mismatch" $e "$f" "$(grep -m1 -iE 'mismatch|verify error|verification error' "$f")"

for p in 587 993; do
  f=$OUT/A-tls11-$p.txt
  # SECLEVEL=0 hace que el CLIENTE sí ofrezca TLS 1.1; si falla, lo rechazó el servidor
  tls_info $p -tls1_1 -cipher 'DEFAULT:@SECLEVEL=0' > "$f"
  ! grep -q "Protocol version: TLSv1.1" "$f"; e=$?
  registrar "A5-$p" "Servidor rechaza TLS 1.1 en $p" "handshake fallido" $e "$f" \
    "$(grep -m1 -iE 'alert|error|unsupported|no protocols' "$f")"
done

# ===== Bloque B: nada de credenciales ni envío sin TLS ==================
f=$OUT/B-ehlo-sin-tls.txt
smtp_claro "EHLO prueba.lab.test" "QUIT" > "$f"
grep -q "STARTTLS" "$f" && ! grep -q "AUTH" "$f"; e=$?
registrar "B1" "Antes de STARTTLS se anuncia STARTTLS pero NO AUTH" \
  "250-STARTTLS sin 250-AUTH" $e "$f" "$(grep -m1 STARTTLS "$f")"

f=$OUT/B-auth-sin-tls.txt
smtp_claro "EHLO prueba.lab.test" "AUTH PLAIN dGVzdAB0ZXN0AHRlc3Q=" "QUIT" > "$f"
buscar "$f" "^5[0-9][0-9].*" >/dev/null && grep -qE "^530|^503" "$f"; e=$?
registrar "B2" "AUTH sin TLS rechazado (587)" "530 Must issue a STARTTLS" $e "$f" \
  "$(grep -m1 -E '^5[0-9][0-9]' "$f")"

f=$OUT/B-envio-sin-tls.txt
smtp_claro "EHLO prueba.lab.test" "MAIL FROM:<ana@lab.test>" "QUIT" > "$f"
grep -q "^530" "$f"; e=$?
registrar "B3" "Envío sin TLS rechazado (587)" "530 Must issue a STARTTLS" $e "$f" \
  "$(grep -m1 -E '^5[0-9][0-9]' "$f")"

f=$OUT/B-imap-143.txt
if nc -z -w 3 "$HOST" 143 > "$f" 2>&1; then e=1; l="puerto 143 ABIERTO"; else e=0; l="puerto 143 cerrado"; fi
registrar "B4" "IMAP sin cifrado (143) no disponible" "conexión rechazada" $e "$f" "$l"

f=$OUT/B-envio-sin-auth.txt
smtp_tls "EHLO prueba.lab.test" "MAIL FROM:<ana@lab.test>" "RCPT TO:<pedro@lab.test>" "QUIT" > "$f"
grep -qiE "^5[0-9][0-9].*(denied|rejected)" "$f"; e=$?
registrar "B5" "Dentro de TLS pero SIN autenticar: envío rechazado" "554 Access denied" $e "$f" \
  "$(grep -m1 -E '^5[0-9][0-9]' "$f")"

# ===== Bloque C: pruebas autenticadas ===================================
if [ -n "$LAB_USER" ]; then
  AUTH=$(printf '\0%s\0%s' "$LAB_USER" "$LAB_PASS" | base64 -w0)
  if [ "$LAB_USER" = "ana@lab.test" ]; then OTRO=pedro@lab.test; else OTRO=ana@lab.test; fi

  f=$OUT/C-auth-ok.txt
  smtp_tls "EHLO prueba.lab.test" "AUTH PLAIN $AUTH" "QUIT" > "$f"
  grep -q "^235" "$f"; e=$?
  registrar "C1" "Autenticación correcta dentro de STARTTLS" "235 Authentication successful" $e "$f" \
    "$(grep -m1 -E '^235|^535' "$f")"

  f=$OUT/C-suplantacion.txt
  smtp_tls "EHLO prueba.lab.test" "AUTH PLAIN $AUTH" "MAIL FROM:<$OTRO>" "RCPT TO:<$OTRO>" "QUIT" > "$f"
  grep -qi "not owned by user" "$f"; e=$?
  registrar "C2" "$LAB_USER no puede enviar como $OTRO" "553 Sender address rejected: not owned by user" $e "$f" \
    "$(grep -m1 -E '^5[0-9][0-9]' "$f")"

  f=$OUT/C-relay-externo.txt
  smtp_tls "EHLO prueba.lab.test" "AUTH PLAIN $AUTH" "MAIL FROM:<$LAB_USER>" "RCPT TO:<alguien@example.com>" "QUIT" > "$f"
  grep -qi "Relay access denied" "$f"; e=$?
  registrar "C3" "Autenticado, pero destino externo rechazado" "554 Relay access denied" $e "$f" \
    "$(grep -m1 -E '^5[0-9][0-9]' "$f")"

  f=$OUT/C-imap-clave-mala.txt
  imap_tls "a1 LOGIN $LAB_USER clave-equivocada" "a2 LOGOUT" > "$f"
  grep -q "^a1 NO" "$f"; e=$?
  registrar "C4" "IMAP rechaza contraseña incorrecta" "a1 NO [AUTHENTICATIONFAILED]" $e "$f" \
    "$(grep -m1 '^a1' "$f")"

  f=$OUT/C-imap-ok.txt
  imap_tls "a1 LOGIN $LAB_USER $LAB_PASS" "a2 LOGOUT" > "$f"
  grep -q "^a1 OK" "$f"; e=$?
  registrar "C5" "IMAP con TLS implícito: login correcto" "a1 OK Logged in" $e "$f" \
    "$(grep -m1 '^a1' "$f")"

  f=$OUT/C-envio-legitimo.txt
  smtp_tls "EHLO prueba.lab.test" "AUTH PLAIN $AUTH" "MAIL FROM:<$LAB_USER>" "RCPT TO:<$OTRO>" \
    "DATA" "From: <$LAB_USER>" "To: <$OTRO>" "Subject: Prueba automatizada $TS" "" \
    "Mensaje ficticio enviado por scripts/probar.sh" "." "QUIT" > "$f"
  grep -qE "^250 .*queued" "$f"; e=$?
  registrar "C6" "Envío legítimo $LAB_USER -> $OTRO" "250 queued" $e "$f" \
    "$(grep -E '^250 .*queued|^5[0-9][0-9]' "$f" | head -1)"
else
  echo "${GRIS}(Pruebas autenticadas omitidas: usen LAB_USER=ana@lab.test scripts/probar.sh)${NORMAL}"
fi


# ===== Bloque D: fase de seguridad (puerto 25, DMARC, adjuntos, DKIM) ===
# Requiere: puerto 25 publicado, el PC 2 autorizado en firewall-lab.sh y
# DMARC activo (scripts/dmarc.sh on en el PC 1). D2 y D3 FALLAN a propósito
# si DMARC está desactivado: esa es la demo "antes".
ID_MSG=$(date +%s%N)

f=$OUT/D-25-remitente-ajeno.txt
smtp25 "EHLO pc2.lab.test" "MAIL FROM:<alguien@otro.test>" "RCPT TO:<pedro@lab.test>" \
  "DATA" "From: Alguien <alguien@otro.test>" "To: <pedro@lab.test>" "Subject: Correo de otro dominio $TS" \
  "Message-ID: <d1-$ID_MSG@otro.test>" "Date: $(date -R)" "" "Correo ficticio de un dominio sin DMARC." "." "QUIT" > "$f"
grep -qE "^250 .*queued" "$f"; e=$?
registrar "D1" "Puerto 25 recibe correo de un dominio ajeno (control)" "250 queued" $e "$f" \
  "$(grep -E '^250 .*queued|^[45][0-9][0-9]' "$f" | head -1)"

f=$OUT/D-25-suplantacion-total.txt
smtp25 "EHLO atacante.example" "MAIL FROM:<ana@lab.test>" "RCPT TO:<pedro@lab.test>" \
  "DATA" "From: Ana <ana@lab.test>" "To: <pedro@lab.test>" "Subject: Urgente: confirma tu clave $TS" \
  "Message-ID: <d2-$ID_MSG@atacante.example>" "Date: $(date -R)" "" "Mensaje FALSO de prueba (laboratorio)." "." "QUIT" > "$f"
grep -qE "^5[0-9][0-9].*(politica|policy|rejected|Rechazado)" "$f"; e=$?
registrar "D2" "Suplantación por el 25 (sobre y From: ana@lab.test) rechazada por DMARC" "554 Rechazado (DMARC)" $e "$f" \
  "$(grep -E '^250 .*queued|^[45][0-9][0-9]' "$f" | tail -1)"

f=$OUT/D-25-suplantacion-cabecera.txt
smtp25 "EHLO atacante.example" "MAIL FROM:<atacante@otro.test>" "RCPT TO:<pedro@lab.test>" \
  "DATA" "From: Ana <ana@lab.test>" "To: <pedro@lab.test>" "Subject: Factura pendiente $TS" \
  "Message-ID: <d3-$ID_MSG@atacante.example>" "Date: $(date -R)" "" "Mensaje FALSO de prueba (laboratorio)." "." "QUIT" > "$f"
grep -qE "^5[0-9][0-9].*(politica|policy|rejected|Rechazado)" "$f"; e=$?
registrar "D3" "Solo el From: visible falsificado (sobre ajeno): rechazado por DMARC" "554 Rechazado (DMARC)" $e "$f" \
  "$(grep -E '^250 .*queued|^[45][0-9][0-9]' "$f" | tail -1)"

if [ -n "$LAB_USER" ]; then
  adjunto() {  # adjunto extensión archivo-de-salida
    smtp_tls "EHLO prueba.lab.test" "AUTH PLAIN $AUTH" "MAIL FROM:<$LAB_USER>" "RCPT TO:<$OTRO>" "DATA" \
      "From: <$LAB_USER>" "To: <$OTRO>" "Subject: Adjunto .$1 $TS" "MIME-Version: 1.0" \
      'Content-Type: multipart/mixed; boundary="LIMITE"' "" "--LIMITE" "Content-Type: text/plain; charset=utf-8" "" \
      "Adjunto de prueba." "--LIMITE" "Content-Type: application/octet-stream; name=\"factura.$1\"" \
      "Content-Disposition: attachment; filename=\"factura.$1\"" "Content-Transfer-Encoding: base64" "" \
      "UHJ1ZWJhIGRlIGxhYm9yYXRvcmlv" "--LIMITE--" "." "QUIT" > "$2"
  }
  f=$OUT/D-adjunto-exe.txt; adjunto exe "$f"

  # D4: el mismo .exe pero con el nombre declarado según RFC 2231 (filename*),
  # que antes se colaba. El filtro debe rechazar también esta variante.
  g=$OUT/D-adjunto-exe-rfc2231.txt
  smtp_tls "EHLO prueba.lab.test" "AUTH PLAIN $AUTH" "MAIL FROM:<$LAB_USER>" "RCPT TO:<$OTRO>" "DATA" \
    "From: <$LAB_USER>" "To: <$OTRO>" "Subject: Adjunto .exe RFC 2231 $TS" "MIME-Version: 1.0" \
    'Content-Type: multipart/mixed; boundary="LIMITE"' "" "--LIMITE" "Content-Type: text/plain; charset=utf-8" "" \
    "Adjunto de prueba." "--LIMITE" "Content-Type: application/octet-stream; name*=UTF-8''factura.exe" \
    "Content-Disposition: attachment; filename*=UTF-8''factura.exe" "Content-Transfer-Encoding: base64" "" \
    "UHJ1ZWJhIGRlIGxhYm9yYXRvcmlv" "--LIMITE--" "." "QUIT" > "$g"

  grep -qi "Adjunto peligroso" "$f" && grep -qi "Adjunto peligroso" "$g"; e=$?
  registrar "D4" "Adjunto .exe rechazado, también con nombre RFC 2231 (filename*)" "550 Adjunto peligroso (ambos)" $e "$f" \
    "$(grep -E '^250 .*queued|^5[0-9][0-9]' "$f" | tail -1) · RFC 2231: $(grep -E '^250 .*queued|^5[0-9][0-9]' "$g" | tail -1)"

  f=$OUT/D-adjunto-pdf.txt; adjunto pdf "$f"
  grep -qE "^250 .*queued" "$f"; e=$?
  registrar "D5" "Adjunto .pdf aceptado (control)" "250 queued" $e "$f" \
    "$(grep -E '^250 .*queued|^5[0-9][0-9]' "$f" | tail -1)"

  # D6: lo enviado por 587 sale firmado con DKIM. Se lo envía a sí mismo y lo lee por IMAP.
  ASUNTO="Firma DKIM $ID_MSG"
  f=$OUT/D-dkim-firma.txt
  smtp_tls "EHLO prueba.lab.test" "AUTH PLAIN $AUTH" "MAIL FROM:<$LAB_USER>" "RCPT TO:<$LAB_USER>" "DATA" \
    "From: <$LAB_USER>" "To: <$LAB_USER>" "Subject: $ASUNTO" "" "Mensaje para comprobar la firma DKIM." "." "QUIT" > "$f"
  sleep 3
  imap_tls "a1 LOGIN $LAB_USER $LAB_PASS" "a2 SELECT INBOX" \
    "a3 FETCH * (BODY.PEEK[HEADER.FIELDS (SUBJECT DKIM-SIGNATURE)])" "a4 LOGOUT" >> "$f"
  grep -q "$ASUNTO" "$f" && grep -q "d=lab.test" "$f" && grep -q "s=taller3-" "$f"; e=$?
  registrar "D6" "Correo enviado por 587 llega con firma DKIM (d=lab.test, s=taller3-N)" "DKIM-Signature presente" $e "$f" \
    "$(grep -m1 -oE 'DKIM-Signature: v=1; a=[^;]+; c=[^;]+; d=[^;]+; s=[^;]+;?' "$f")"

  # D7: autenticado como LAB_USER pero con From: visible de otro usuario
  f=$OUT/D-from-distinto-usuario.txt
  smtp_tls "EHLO prueba.lab.test" "AUTH PLAIN $AUTH" "MAIL FROM:<$LAB_USER>" "RCPT TO:<$OTRO>" "DATA" \
    "From: <$OTRO>" "To: <$OTRO>" "Subject: Suplantacion interna $TS" "" "Mensaje con From: falso." "." "QUIT" > "$f"
  grep -qE "^5[0-9][0-9]" "$f" && ! grep -qE "^250 .*queued" "$f"; e=$?
  registrar "D7" "Autenticado como $LAB_USER con From: $OTRO: rechazado" "554 Rechazado" $e "$f" \
    "$(grep -E '^250 .*queued|^5[0-9][0-9]' "$f" | tail -1)"

  # D9: antivirus con el archivo de prueba estándar EICAR (inofensivo)
  f=$OUT/D-antivirus-eicar.txt
  smtp_tls "EHLO prueba.lab.test" "AUTH PLAIN $AUTH" "MAIL FROM:<$LAB_USER>" "RCPT TO:<$OTRO>" "DATA" \
    "From: <$LAB_USER>" "To: <$OTRO>" "Subject: Prueba antivirus $TS" "MIME-Version: 1.0" \
    'Content-Type: multipart/mixed; boundary="LIMITE"' "" "--LIMITE" "Content-Type: text/plain" "" \
    "Adjunto EICAR (archivo de prueba estandar de antivirus)." "--LIMITE" \
    'Content-Type: application/octet-stream; name="eicar.txt"' \
    'Content-Disposition: attachment; filename="eicar.txt"' "Content-Transfer-Encoding: base64" "" \
    "WDVPIVAlQEFQWzRcUFpYNTQoUF4pN0NDKTd9JEVJQ0FSLVNUQU5EQVJELUFOVElWSVJVUy1URVNULUZJTEUhJEgrSCo=" \
    "--LIMITE--" "." "QUIT" > "$f"
  grep -qE "^5[0-9][0-9]" "$f" && ! grep -qE "^250 .*queued" "$f"; e=$?
  registrar "D9" "Antivirus: adjunto EICAR rechazado (ClamAV)" "554 Rechazado" $e "$f" \
    "$(grep -E '^250 .*queued|^5[0-9][0-9]' "$f" | tail -1)"
fi

# D8: SMTP smuggling. Se esconde un segundo correo detrás de un fin de DATA
# falso (<LF>.<CR><LF>). Protegido: Postfix solo acepta <CR><LF>.<CR><LF>,
# así que hay UN solo correo. Vulnerable: aparecerían DOS "queued".
f=$OUT/D-smtp-smuggling.txt
{
  sleep 1
  for c in "EHLO pc2.lab.test" "MAIL FROM:<alguien@otro.test>" "RCPT TO:<pedro@lab.test>" "DATA"; do
    printf '%s\r\n' "$c"; sleep 1
  done
  printf 'From: <alguien@otro.test>\r\nTo: <pedro@lab.test>\r\nSubject: Correo visible %s\r\nMessage-ID: <d8-%s@otro.test>\r\nDate: %s\r\n\r\nTexto legitimo.\r\n' "$TS" "$TS" "$(date -R)"
  printf '\n.\r\nMAIL FROM:<ventas@otro.test>\r\nRCPT TO:<pedro@lab.test>\r\nDATA\r\n'
  printf 'From: <ventas@otro.test>\r\nSubject: Correo de CONTRABANDO %s\r\n\r\nNo deberia existir como correo aparte.\r\n' "$TS"
  printf '\r\n.\r\n'
  sleep 3; printf 'QUIT\r\n'; sleep 1
} | timeout 40 nc -w 8 "$HOST" 25 > "$f" 2>&1
n=$(grep -cE "^250 .*queued" "$f")
[ "$n" -eq 1 ]; e=$?
registrar "D8" "SMTP smuggling: el correo escondido NO se acepta como un segundo mensaje" "1 solo 250 queued" $e "$f" \
  "mensajes aceptados: $n (vulnerable = 2)"

# D10: fuerza bruta. Varios AUTH con contraseña errónea en una sesión:
# tras 6 errores Postfix corta la conexión. Se ejecuta AL FINAL porque
# deja a este equipo frenado durante ~1 minuto.
f=$OUT/D-fuerza-bruta.txt
MALA=$(printf '\0%s\0%s' "${LAB_USER:-ana@lab.test}" "contrasena-incorrecta" | base64 -w0)
# Cada fallo tarda ~2-4 s (retraso de Dovecot + espera de Postfix): se deja tiempo
{ sleep 2; printf 'EHLO atacante.lab.test\r\n'; sleep 1
  for i in 1 2 3 4 5 6 7 8; do printf 'AUTH PLAIN %s\r\n' "$MALA"; sleep 5; done
  printf 'QUIT\r\n'; sleep 1
} | timeout 70 openssl s_client -starttls smtp -connect "$HOST:587" -servername "$HOST" \
    -CAfile "$CA" -verify_hostname "$HOST" -verify_return_error -quiet > "$f" 2>&1
grep -qiE "too many|421" "$f"; e=$?
registrar "D10" "Fuerza bruta: tras varios AUTH fallidos el servidor corta la sesión" "421 too many errors" $e "$f" \
  "$(grep -iE 'too many|^421' "$f" | head -1) (fallos 535: $(grep -c '^535' "$f"))"
echo "${GRIS}(D10 deja frenado a este equipo ~1 minuto: esperen antes de usar Thunderbird)${NORMAL}"

echo
echo "== Resultado: $OK de $TOTAL pruebas pasan"

cat > "$OUT/reporte.html" <<EOF
<!DOCTYPE html><html lang="es"><head><meta charset="utf-8">
<title>Taller 3 - Pruebas $TS</title>
<style>
 body{font-family:system-ui,sans-serif;margin:2rem;color:#222}
 table{border-collapse:collapse;width:100%} td,th{border:1px solid #ccc;padding:.4rem .6rem;vertical-align:top;font-size:.9rem}
 th{background:#f2f2f2;text-align:left} tr.ok td:nth-child(4){color:#137333} tr.ko td:nth-child(4){color:#b3261e}
 code{font-size:.8rem;white-space:pre-wrap} .res{font-size:1.4rem;margin:1rem 0}
</style></head><body>
<h1>Taller 3: pruebas de correo con TLS y seguridad</h1>
<p>Servidor: <b>$HOST</b> · Fecha: $(date) · Equipo cliente: $(hostname)</p>
<p class="res"><b>$OK de $TOTAL</b> pruebas pasan</p>
<table><tr><th>ID</th><th>Prueba</th><th>Esperado</th><th>Resultado</th><th>Evidencia</th></tr>
$FILAS
</table>
<p><small>Salida completa de cada prueba en los archivos .txt de esta carpeta. Generado sin conexión a ningún servicio web.</small></p>
</body></html>
EOF

# No dejar credenciales en las evidencias. Van por entorno, no en argv:
# /proc/<pid>/cmdline lo puede leer cualquier usuario. \Q...\E hace literal
# el patrón aunque la contraseña lleve # & * \ o [.
if [ -n "$LAB_USER" ]; then
  AUTH="$AUTH" LAB_PASS="$LAB_PASS" perl -pi -e \
    's/\Q$ENV{AUTH}\E/[credencial-oculta]/g; s/\Q$ENV{LAB_PASS}\E/[clave-oculta]/g' "$OUT"/*
  if grep -RFq -- "$LAB_PASS" "$OUT" || grep -RFq -- "$AUTH" "$OUT"; then
    echo "ERROR: quedaron credenciales en $OUT"; exit 1
  fi
fi

echo "Reporte: $OUT/reporte.html"
[ "$OK" -eq "$TOTAL" ]
