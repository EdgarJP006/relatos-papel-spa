#!/bin/bash
# User data de la plantilla de lanzamiento del FRONTEND (capa de presentación).
# AMI: Amazon Linux 2023. Subredes públicas. Detrás del ALB (regla por defecto /).
set -euxo pipefail
export HOME=/root

BUCKET="__BUCKET__"   # bucket S3 con relatos-src.tgz (lo rellena crear-infra.sh)
NODE_VERSION="v22.12.0"

dnf install -y nginx tar xz

# Node.js (solo para compilar la SPA con Vite)
curl -fsSL "https://nodejs.org/dist/${NODE_VERSION}/node-${NODE_VERSION}-linux-x64.tar.xz" \
  | tar -xJ -C /opt
export PATH="/opt/node-${NODE_VERSION}-linux-x64/bin:$PATH"

# Compilar la SPA
mkdir -p /opt/relatos
aws s3 cp "s3://$BUCKET/relatos-src.tgz" /tmp/relatos-src.tgz
tar -xzf /tmp/relatos-src.tgz -C /opt/relatos
cd /opt/relatos
npm install --no-audit --no-fund
npm run build
rm -rf /usr/share/nginx/html/*
cp -r dist/* /usr/share/nginx/html/

# Identificar la instancia (para demostrar el balanceo entre AZ)
TOKEN=$(curl -s -X PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 300")
IID=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" http://169.254.169.254/latest/meta-data/instance-id)
AZ=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" http://169.254.169.254/latest/meta-data/placement/availability-zone)
echo "{\"capa\":\"frontend\",\"instanceId\":\"$IID\",\"az\":\"$AZ\"}" > /usr/share/nginx/html/instance.json

# nginx: SPA con React Router (todas las rutas sirven index.html)
cat > /etc/nginx/conf.d/relatos.conf <<'NGINX'
server {
    listen 80 default_server;
    root /usr/share/nginx/html;
    index index.html;

    location = /health { return 200 "ok\n"; add_header Content-Type text/plain; }
    location /assets/ { expires 7d; }
    location / { try_files $uri $uri/ /index.html; }
}
NGINX
# quitar el server por defecto de nginx.conf para que mande el nuestro
sed -i '/^    server {/,/^    }/d' /etc/nginx/nginx.conf

systemctl enable --now nginx
