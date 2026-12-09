#!/bin/bash
# User data de la plantilla de lanzamiento del BACKEND (capa de negocio / API).
# AMI: Amazon Linux 2023. Subredes PRIVADAS (salida a Internet por NAT Gateway).
# Detrás del ALB con la regla /api/* -> target group del backend (puerto 3000).
set -euxo pipefail

# >>> Rellenar con los datos de RDS <<<
DB_HOST="CAMBIAR-endpoint-de-rds.xxxxxx.us-east-1.rds.amazonaws.com"
DB_USER="admin"
DB_PASSWORD="CAMBIAR"
DB_NAME="relatos"

REPO_URL="https://github.com/EdgarJP006/relatos-papel-spa.git"
BRANCH="aws-alta-disponibilidad"
NODE_VERSION="v22.12.0"

dnf install -y git tar xz

curl -fsSL "https://nodejs.org/dist/${NODE_VERSION}/node-${NODE_VERSION}-linux-x64.tar.xz" \
  | tar -xJ -C /opt
ln -sf "/opt/node-${NODE_VERSION}-linux-x64/bin/node" /usr/local/bin/node
ln -sf "/opt/node-${NODE_VERSION}-linux-x64/bin/npm" /usr/local/bin/npm

git clone --depth 1 -b "$BRANCH" "$REPO_URL" /opt/relatos
cd /opt/relatos/backend
/usr/local/bin/npm ci --omit=dev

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
