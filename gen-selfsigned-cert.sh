#!/usr/bin/env bash
# Loob Nginxi jaoks iseallkirjastatud sertifikaadi (arenduseks ja demoks).
# Toodangu-domeeni jaoks kasuta Let's Encrypti — vt docs/ADMIN_MANUAL.md, jaotis 8.
#
# Kasutamine:  ./scripts/gen-selfsigned-cert.sh [domeen] [päevi]
#   ./scripts/gen-selfsigned-cert.sh localhost
#   ./scripts/gen-selfsigned-cert.sh shop.example.ee 365
# Tulemus: certs/fullchain.pem ja certs/privkey.pem
set -euo pipefail

DOMAIN="${1:-localhost}"
DOMAIN="${DOMAIN%%:*}"          # eemalda port, kui on antud localhost:8443
DAYS="${2:-365}"
OUT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/certs"

command -v openssl >/dev/null || { echo "Viga: openssl ei leitud" >&2; exit 1; }

if [[ "$DOMAIN" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  SAN="IP:${DOMAIN},DNS:localhost"
elif [[ "$DOMAIN" == "localhost" ]]; then
  SAN="DNS:localhost"
else
  SAN="DNS:${DOMAIN},DNS:localhost"
fi

if [[ -e "$OUT_DIR/fullchain.pem" || -e "$OUT_DIR/privkey.pem" ]]; then
  echo "Sertifikaat on kaustas $OUT_DIR juba olemas. Uue loomiseks kustuta fullchain.pem ja privkey.pem." >&2
  exit 1
fi

mkdir -p "$OUT_DIR"
openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days "$DAYS" \
  -keyout "$OUT_DIR/privkey.pem" -out "$OUT_DIR/fullchain.pem" \
  -subj "/O=EE-bali/CN=${DOMAIN}" \
  -addext "subjectAltName=${SAN}" 2>/dev/null
chmod 600 "$OUT_DIR/privkey.pem"

echo "Valmis: $OUT_DIR/fullchain.pem, $OUT_DIR/privkey.pem (domeen: ${DOMAIN}, ${DAYS} p)"
echo "Brauser näitab iseallkirjastatud sertifikaadi kohta hoiatust — see on ootuspärane."
