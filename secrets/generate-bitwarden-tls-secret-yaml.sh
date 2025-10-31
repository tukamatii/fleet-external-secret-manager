#!/bin/bash

set -euo pipefail

NAMESPACE=${1:-external-secrets}
SECRET_NAME=${2:-bitwarden-tls-certs}
COMMON_NAME=${3:-bitwarden-sdk-server.external-secrets.svc.cluster.local}

TMPDIR=$(mktemp -d)
CA_KEY="$TMPDIR/ca.key"
CA_CERT="$TMPDIR/ca.crt"
SERVER_KEY="$TMPDIR/server.key"
SERVER_CSR="$TMPDIR/server.csr"
SERVER_CERT="$TMPDIR/server.crt"

# 1. Генерация CA
openssl genrsa -out "$CA_KEY" 2048 >/dev/null 2>&1
openssl req -x509 -new -nodes -key "$CA_KEY" -sha256 -days 3650 \
  -out "$CA_CERT" -subj "/CN=bitwarden-ca" >/dev/null 2>&1

# 2. Генерация серверного ключа и CSR
openssl genrsa -out "$SERVER_KEY" 2048 >/dev/null 2>&1
openssl req -new -key "$SERVER_KEY" -out "$SERVER_CSR" \
  -subj "/CN=$COMMON_NAME" \
  -addext "subjectAltName=DNS:$COMMON_NAME" >/dev/null 2>&1

# 3. Подпись серверного сертификата CA
openssl x509 -req -in "$SERVER_CSR" -CA "$CA_CERT" -CAkey "$CA_KEY" -CAcreateserial \
  -out "$SERVER_CERT" -days 365 -sha256 \
  -extfile <(printf "subjectAltName=DNS:%s" "$COMMON_NAME") >/dev/null 2>&1

# 4. Кодирование в base64
CA_CRT_B64=$(base64 -w 0 < "$CA_CERT")
TLS_CRT_B64=$(base64 -w 0 < "$SERVER_CERT")
TLS_KEY_B64=$(base64 -w 0 < "$SERVER_KEY")

# 5. Вывод YAML
cat <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: $SECRET_NAME
  namespace: $NAMESPACE
type: kubernetes.io/tls

  ca.crt: $CA_CRT_B64
  tls.crt: $TLS_CRT_B64
  tls.key: $TLS_KEY_B64
EOF

# Очистка
rm -rf "$TMPDIR"
