#!/bin/bash
# User data de la plantilla de lanzamiento del BACKEND (capa de negocio / API).
# AMI: Amazon Linux 2023. Subredes PRIVADAS (salida a Internet por NAT Gateway).
# Detrás del ALB con la regla /api/* -> target group del backend (puerto 3000).
set -euxo pipefail
export HOME=/root

# >>> Rellenar con los datos de RDS <<<
DB_HOST="__DB_HOST__"
DB_USER="admin"
DB_PASSWORD="__DB_PASSWORD__"
DB_NAME="relatos"

BUCKET="__BUCKET__"   # bucket S3 con relatos-src.tgz (lo rellena crear-infra.sh)
NODE_VERSION="v22.12.0"

dnf install -y tar xz

curl -fsSL "https://nodejs.org/dist/${NODE_VERSION}/node-${NODE_VERSION}-linux-x64.tar.xz" \
  | tar -xJ -C /opt
ln -sf "/opt/node-${NODE_VERSION}-linux-x64/bin/node" /usr/local/bin/node
ln -sf "/opt/node-${NODE_VERSION}-linux-x64/bin/npm" /usr/local/bin/npm
export PATH="/opt/node-${NODE_VERSION}-linux-x64/bin:$PATH"

mkdir -p /opt/relatos
aws s3 cp "s3://$BUCKET/relatos-src.tgz" /tmp/relatos-src.tgz
tar -xzf /tmp/relatos-src.tgz -C /opt/relatos
cd /opt/relatos/backend
/usr/local/bin/npm install --omit=dev --no-audit --no-fund

useradd --system --no-create-home relatos || true

cat > /etc/relatos-api.env <<ENV
PORT=3000
DB_HOST=$DB_HOST
DB_USER=$DB_USER
DB_PASSWORD=$DB_PASSWORD
DB_NAME=$DB_NAME
ENV
chmod 600 /etc/relatos-api.env

cat > /etc/systemd/system/relatos-api.service <<'UNIT'
[Unit]
Description=API Relatos de Papel
After=network-online.target
Wants=network-online.target

[Service]
EnvironmentFile=/etc/relatos-api.env
WorkingDirectory=/opt/relatos/backend
ExecStart=/usr/local/bin/node server.js
Restart=always
RestartSec=5
User=relatos

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable --now relatos-api
