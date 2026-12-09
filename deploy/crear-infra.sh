#!/bin/bash
# Crea toda la infraestructura de alta disponibilidad en AWS Learner Lab (us-east-1).
# Uso (en la terminal del Learner Lab, junto a relatos-src.tgz):  bash crear-infra.sh
# Cada paso guarda los IDs en infra.env, así que se puede relanzar si se corta.
set -euo pipefail
export AWS_DEFAULT_REGION=us-east-1
STATE=infra.env; touch $STATE; source $STATE
save() { echo "$1=\"$2\"" >> $STATE; eval "$1=\"$2\""; echo "  $1=$2"; }
tag() { echo "ResourceType=$1,Tags=[{Key=Name,Value=$2},{Key=Proyecto,Value=relatos}]"; }
AZ1=us-east-1a; AZ2=us-east-1b
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)

echo "== 1. Red: VPC, subredes, IGW, NAT, tablas de rutas"
[ -n "${VPC:-}" ] || save VPC $(aws ec2 create-vpc --cidr-block 10.0.0.0/16 --tag-specifications "$(tag vpc relatos-vpc)" --query Vpc.VpcId --output text)
aws ec2 modify-vpc-attribute --vpc-id $VPC --enable-dns-hostnames
[ -n "${PUB1:-}" ]  || save PUB1  $(aws ec2 create-subnet --vpc-id $VPC --cidr-block 10.0.1.0/24  --availability-zone $AZ1 --tag-specifications "$(tag subnet relatos-publica-a)"  --query Subnet.SubnetId --output text)
[ -n "${PUB2:-}" ]  || save PUB2  $(aws ec2 create-subnet --vpc-id $VPC --cidr-block 10.0.2.0/24  --availability-zone $AZ2 --tag-specifications "$(tag subnet relatos-publica-b)"  --query Subnet.SubnetId --output text)
[ -n "${PRIV1:-}" ] || save PRIV1 $(aws ec2 create-subnet --vpc-id $VPC --cidr-block 10.0.11.0/24 --availability-zone $AZ1 --tag-specifications "$(tag subnet relatos-privada-a)" --query Subnet.SubnetId --output text)
[ -n "${PRIV2:-}" ] || save PRIV2 $(aws ec2 create-subnet --vpc-id $VPC --cidr-block 10.0.12.0/24 --availability-zone $AZ2 --tag-specifications "$(tag subnet relatos-privada-b)" --query Subnet.SubnetId --output text)
for s in $PUB1 $PUB2; do aws ec2 modify-subnet-attribute --subnet-id $s --map-public-ip-on-launch; done
if [ -z "${IGW:-}" ]; then
  save IGW $(aws ec2 create-internet-gateway --tag-specifications "$(tag internet-gateway relatos-igw)" --query InternetGateway.InternetGatewayId --output text)
  aws ec2 attach-internet-gateway --internet-gateway-id $IGW --vpc-id $VPC
fi
if [ -z "${RT_PUB:-}" ]; then
  save RT_PUB $(aws ec2 create-route-table --vpc-id $VPC --tag-specifications "$(tag route-table relatos-rt-publica)" --query RouteTable.RouteTableId --output text)
  aws ec2 create-route --route-table-id $RT_PUB --destination-cidr-block 0.0.0.0/0 --gateway-id $IGW >/dev/null
  for s in $PUB1 $PUB2; do aws ec2 associate-route-table --route-table-id $RT_PUB --subnet-id $s >/dev/null; done
fi
if [ -z "${NAT:-}" ]; then
  save EIP $(aws ec2 allocate-address --domain vpc --tag-specifications "$(tag elastic-ip relatos-nat-eip)" --query AllocationId --output text)
  save NAT $(aws ec2 create-nat-gateway --subnet-id $PUB1 --allocation-id $EIP --tag-specifications "$(tag natgateway relatos-nat)" --query NatGateway.NatGatewayId --output text)
fi
echo "  esperando al NAT Gateway..."; aws ec2 wait nat-gateway-available --nat-gateway-ids $NAT
if [ -z "${RT_PRIV:-}" ]; then
  save RT_PRIV $(aws ec2 create-route-table --vpc-id $VPC --tag-specifications "$(tag route-table relatos-rt-privada)" --query RouteTable.RouteTableId --output text)
  aws ec2 create-route --route-table-id $RT_PRIV --destination-cidr-block 0.0.0.0/0 --nat-gateway-id $NAT >/dev/null
  for s in $PRIV1 $PRIV2; do aws ec2 associate-route-table --route-table-id $RT_PRIV --subnet-id $s >/dev/null; done
fi

echo "== 2. Grupos de seguridad"
mksg() { aws ec2 create-security-group --vpc-id $VPC --group-name $1 --description "$2" --tag-specifications "$(tag security-group $1)" --query GroupId --output text; }
if [ -z "${SG_ALB:-}" ]; then
  save SG_ALB $(mksg relatos-sg-alb "ALB publico: HTTP desde Internet")
  aws ec2 authorize-security-group-ingress --group-id $SG_ALB --protocol tcp --port 80 --cidr 0.0.0.0/0 >/dev/null
fi
if [ -z "${SG_FE:-}" ]; then
  save SG_FE $(mksg relatos-sg-frontend "Frontend: HTTP solo desde el ALB")
  aws ec2 authorize-security-group-ingress --group-id $SG_FE --protocol tcp --port 80 --source-group $SG_ALB >/dev/null
fi
if [ -z "${SG_BE:-}" ]; then
  save SG_BE $(mksg relatos-sg-backend "Backend API: 3000 solo desde el ALB")
  aws ec2 authorize-security-group-ingress --group-id $SG_BE --protocol tcp --port 3000 --source-group $SG_ALB >/dev/null
fi
if [ -z "${SG_DB:-}" ]; then
  save SG_DB $(mksg relatos-sg-rds "RDS MySQL: 3306 solo desde el backend")
  aws ec2 authorize-security-group-ingress --group-id $SG_DB --protocol tcp --port 3306 --source-group $SG_BE >/dev/null
fi

echo "== 3. RDS MySQL Multi-AZ (tarda unos 15 minutos)"
if [ -z "${DB_PASSWORD:-}" ]; then save DB_PASSWORD "$(openssl rand -hex 12)"; fi
if [ -z "${DB_CREATED:-}" ]; then
  aws rds create-db-subnet-group --db-subnet-group-name relatos-db-subnets --db-subnet-group-description "Subredes privadas para RDS" --subnet-ids $PRIV1 $PRIV2 >/dev/null
  aws rds create-db-instance --db-instance-identifier relatos-db --engine mysql --db-instance-class db.t3.micro \
    --allocated-storage 20 --storage-type gp2 --master-username admin --master-user-password "$DB_PASSWORD" \
    --db-name relatos --multi-az --no-publicly-accessible --vpc-security-group-ids $SG_DB \
    --db-subnet-group-name relatos-db-subnets --backup-retention-period 1 --tags Key=Name,Value=relatos-db >/dev/null
  save DB_CREATED 1
fi

echo "== 4. Bucket S3 con el código"
BUCKET=relatos-papel-$ACCOUNT
aws s3 mb s3://$BUCKET 2>/dev/null || true
aws s3 cp relatos-src.tgz s3://$BUCKET/relatos-src.tgz
save BUCKET $BUCKET

echo "== 5. Target groups y ALB"
[ -n "${TG_FE:-}" ] || save TG_FE $(aws elbv2 create-target-group --name tg-frontend --protocol HTTP --port 80 --vpc-id $VPC --health-check-path /health --healthy-threshold-count 2 --unhealthy-threshold-count 2 --health-check-interval-seconds 10 --health-check-timeout-seconds 5 --query 'TargetGroups[0].TargetGroupArn' --output text)
[ -n "${TG_BE:-}" ] || save TG_BE $(aws elbv2 create-target-group --name tg-backend --protocol HTTP --port 3000 --vpc-id $VPC --health-check-path /api/health --healthy-threshold-count 2 --unhealthy-threshold-count 2 --health-check-interval-seconds 10 --health-check-timeout-seconds 5 --query 'TargetGroups[0].TargetGroupArn' --output text)
for tg in $TG_FE $TG_BE; do
  aws elbv2 modify-target-group-attributes --target-group-arn $tg --attributes Key=deregistration_delay.timeout_seconds,Value=30 >/dev/null
done
if [ -z "${ALB:-}" ]; then
  save ALB $(aws elbv2 create-load-balancer --name relatos-alb --scheme internet-facing --type application --subnets $PUB1 $PUB2 --security-groups $SG_ALB --query 'LoadBalancers[0].LoadBalancerArn' --output text)
  save LISTENER $(aws elbv2 create-listener --load-balancer-arn $ALB --protocol HTTP --port 80 --default-actions Type=forward,TargetGroupArn=$TG_FE --query 'Listeners[0].ListenerArn' --output text)
  aws elbv2 create-rule --listener-arn $LISTENER --priority 10 --conditions Field=path-pattern,Values='/api/*' --actions Type=forward,TargetGroupArn=$TG_BE >/dev/null
fi
save ALB_DNS $(aws elbv2 describe-load-balancers --load-balancer-arns $ALB --query 'LoadBalancers[0].DNSName' --output text)

AMI=$(aws ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 --query Parameter.Value --output text 2>/dev/null || \
      aws ec2 describe-images --owners amazon --filters 'Name=name,Values=al2023-ami-2023*-x86_64' --query 'sort_by(Images,&CreationDate)[-1].ImageId' --output text)

echo "== 6. Plantilla y Auto Scaling del frontend (subredes públicas)"
if [ -z "${LT_FE:-}" ]; then
  sed "s|__BUCKET__|$BUCKET|" frontend-userdata.sh | base64 -w0 > /tmp/ud-fe
  save LT_FE $(aws ec2 create-launch-template --launch-template-name lt-frontend --launch-template-data "{\"ImageId\":\"$AMI\",\"InstanceType\":\"t3.micro\",\"IamInstanceProfile\":{\"Name\":\"LabInstanceProfile\"},\"SecurityGroupIds\":[\"$SG_FE\"],\"UserData\":\"$(cat /tmp/ud-fe)\",\"TagSpecifications\":[{\"ResourceType\":\"instance\",\"Tags\":[{\"Key\":\"Name\",\"Value\":\"relatos-frontend\"}]}]}" --query LaunchTemplate.LaunchTemplateId --output text)
fi
if [ -z "${ASG_FE:-}" ]; then
  aws autoscaling create-auto-scaling-group --auto-scaling-group-name asg-frontend --launch-template LaunchTemplateId=$LT_FE,Version='$Latest' \
    --min-size 2 --max-size 4 --desired-capacity 2 --vpc-zone-identifier "$PUB1,$PUB2" --target-group-arns $TG_FE \
    --health-check-type ELB --health-check-grace-period 300
  aws autoscaling put-scaling-policy --auto-scaling-group-name asg-frontend --policy-name cpu50 --policy-type TargetTrackingScaling \
    --target-tracking-configuration '{"PredefinedMetricSpecification":{"PredefinedMetricType":"ASGAverageCPUUtilization"},"TargetValue":50}' >/dev/null
  save ASG_FE asg-frontend
fi

echo "== 7. Esperando a RDS..."
aws rds wait db-instance-available --db-instance-identifier relatos-db
save DB_HOST $(aws rds describe-db-instances --db-instance-identifier relatos-db --query 'DBInstances[0].Endpoint.Address' --output text)

echo "== 8. Plantilla y Auto Scaling del backend (subredes privadas)"
if [ -z "${LT_BE:-}" ]; then
  sed -e "s|__BUCKET__|$BUCKET|" -e "s|__DB_HOST__|$DB_HOST|" -e "s|__DB_PASSWORD__|$DB_PASSWORD|" backend-userdata.sh | base64 -w0 > /tmp/ud-be
  save LT_BE $(aws ec2 create-launch-template --launch-template-name lt-backend --launch-template-data "{\"ImageId\":\"$AMI\",\"InstanceType\":\"t3.micro\",\"IamInstanceProfile\":{\"Name\":\"LabInstanceProfile\"},\"SecurityGroupIds\":[\"$SG_BE\"],\"UserData\":\"$(cat /tmp/ud-be)\",\"TagSpecifications\":[{\"ResourceType\":\"instance\",\"Tags\":[{\"Key\":\"Name\",\"Value\":\"relatos-backend\"}]}]}" --query LaunchTemplate.LaunchTemplateId --output text)
fi
if [ -z "${ASG_BE:-}" ]; then
  aws autoscaling create-auto-scaling-group --auto-scaling-group-name asg-backend --launch-template LaunchTemplateId=$LT_BE,Version='$Latest' \
    --min-size 2 --max-size 4 --desired-capacity 2 --vpc-zone-identifier "$PRIV1,$PRIV2" --target-group-arns $TG_BE \
    --health-check-type ELB --health-check-grace-period 300
  aws autoscaling put-scaling-policy --auto-scaling-group-name asg-backend --policy-name cpu50 --policy-type TargetTrackingScaling \
    --target-tracking-configuration '{"PredefinedMetricSpecification":{"PredefinedMetricType":"ASGAverageCPUUtilization"},"TargetValue":50}' >/dev/null
  save ASG_BE asg-backend
fi

echo
echo "LISTO. En 5-8 minutos la app estará en:  http://$ALB_DNS/"
