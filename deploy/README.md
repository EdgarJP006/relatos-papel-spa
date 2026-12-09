# Despliegue en AWS (Learner Lab) con alta disponibilidad

Arquitectura de 3 capas en `us-east-1`, repartida en 2 zonas de disponibilidad (a y b).

```
Internet
   │
[ALB público]  (subredes públicas A y B)
   ├── /api/*  → TG backend  (puerto 3000, health /api/health)
   └── /*      → TG frontend (puerto 80,   health /health)

ASG frontend: EC2 nginx + SPA React   → subredes públicas A y B
ASG backend : EC2 Node.js (Express)   → subredes privadas A y B (salida por NAT)
RDS MySQL Multi-AZ (primaria + standby) → subredes privadas A y B
```

| Recurso | Nombre | Detalle |
|---|---|---|
| VPC | relatos-vpc | 10.0.0.0/16, 2 AZ, 2 subredes públicas, 2 privadas, 1 NAT Gateway |
| SG | relatos-sg-alb | entrada 80 desde 0.0.0.0/0 |
| SG | relatos-sg-frontend | entrada 80 solo desde sg-alb |
| SG | relatos-sg-backend | entrada 3000 solo desde sg-alb |
| SG | relatos-sg-rds | entrada 3306 solo desde sg-backend |
| RDS | relatos-db | MySQL 8, db.t3.micro, **Multi-AZ**, BD inicial `relatos`, subredes privadas |
| Launch template | lt-frontend | AL2023, t3.micro, sg-frontend, IP pública, user data `frontend-userdata.sh`, perfil LabInstanceProfile |
| Launch template | lt-backend | AL2023, t3.micro, sg-backend, user data `backend-userdata.sh` (con el endpoint de RDS) |
| Target group | tg-frontend | HTTP 80, health `/health` |
| Target group | tg-backend | HTTP 3000, health `/api/health` |
| ALB | relatos-alb | internet-facing, subredes públicas; listener 80: `/api/*` → tg-backend, por defecto → tg-frontend |
| ASG | asg-frontend | subredes públicas A/B, min 2 / deseado 2 / max 4, health check ELB, escalado CPU 50 % |
| ASG | asg-backend | subredes privadas A/B, min 2 / deseado 2 / max 4, health check ELB, escalado CPU 50 % |

La API crea las tablas y carga los datos de ejemplo la primera vez que arranca, así que no hace falta conectarse a RDS a mano.

## Pruebas de alta disponibilidad (para el informe)

1. `http://<dns-alb>/instance.json` y `http://<dns-alb>/api/info` varias veces: cambian la instancia y la AZ (balanceo).
2. Terminar una instancia de cada ASG: el ALB deja de enviarle tráfico y el ASG lanza otra.
3. RDS → Acciones → *Reboot with failover*: la API vuelve a responder en 1-2 minutos y el endpoint no cambia.

Usuarios de prueba: `edgar@yopmail.com` / `adriana@yopmail.com`, contraseña `123456`.

## Al terminar
Borrar en este orden para no gastar crédito: ASG → ALB y target groups → RDS → NAT Gateway y su Elastic IP → VPC.
