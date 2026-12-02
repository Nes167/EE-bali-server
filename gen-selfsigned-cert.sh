#!/usr/bin/env bash
# Создаёт самоподписанный сертификат для Nginx (для разработки и демо).
# Для боевого домена используйте Let's Encrypt — см. docs/ADMIN_MANUAL.md, раздел 8.
#
# Использование:  ./scripts/gen-selfsigned-cert.sh [домен] [дней]
#   ./scripts/gen-selfsigned-cert.sh localhost
#   ./scripts/gen-selfsigned-cert.sh shop.example.ee 365
# Результат: certs/fullchain.pem и certs/privkey.pem
set -euo pipefail

DOMAIN="${1:-localhost}"
DOMAIN="${DOMAIN%%:*}"          # отбросить порт, если передан localhost:8443
DAYS="${2:-365}"
OUT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/certs"

command -v openssl >/dev/null || { echo "Ошибка: не найден openssl" >&2; exit 1; }

if [[ "$DOMAIN" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  SAN="IP:${DOMAIN},DNS:localhost"
elif [[ "$DOMAIN" == "localhost" ]]; then
  SAN="DNS:localhost"
else
  SAN="DNS:${DOMAIN},DNS:localhost"
fi

if [[ -e "$OUT_DIR/fullchain.pem" || -e "$OUT_DIR/privkey.pem" ]]; then
  echo "Сертификат уже существует в $OUT_DIR. Удалите fullchain.pem и privkey.pem, чтобы создать новый." >&2
  exit 1
fi

mkdir -p "$OUT_DIR"
openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days "$DAYS" \
  -keyout "$OUT_DIR/privkey.pem" -out "$OUT_DIR/fullchain.pem" \
  -subj "/O=EE-bali/CN=${DOMAIN}" \
  -addext "subjectAltName=${SAN}" 2>/dev/null
chmod 600 "$OUT_DIR/privkey.pem"

echo "Готово: $OUT_DIR/fullchain.pem, $OUT_DIR/privkey.pem (домен: ${DOMAIN}, ${DAYS} дн.)"
echo "Браузер покажет предупреждение о самоподписанном сертификате — это ожидаемо."
