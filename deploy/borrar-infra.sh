#!/bin/bash
# Borra todo lo creado por crear-infra.sh (para no gastar crédito)
source infra.env; export AWS_DEFAULT_REGION=us-east-1
for a in asg-frontend asg-backend; do aws autoscaling delete-auto-scaling-group --auto-scaling-group-name $a --force-delete; done
aws elbv2 delete-load-balancer --load-balancer-arn $ALB
aws rds delete-db-instance --db-instance-identifier relatos-db --skip-final-snapshot --delete-automated-backups
sleep 60
aws elbv2 delete-target-group --target-group-arn $TG_FE; aws elbv2 delete-target-group --target-group-arn $TG_BE
aws ec2 delete-launch-template --launch-template-id $LT_FE; aws ec2 delete-launch-template --launch-template-id $LT_BE
aws ec2 delete-nat-gateway --nat-gateway-id $NAT; aws ec2 wait nat-gateway-deleted --nat-gateway-ids $NAT
aws ec2 release-address --allocation-id $EIP
aws rds wait db-instance-deleted --db-instance-identifier relatos-db
aws rds delete-db-subnet-group --db-subnet-group-name relatos-db-subnets
for sg in $SG_DB $SG_BE $SG_FE $SG_ALB; do aws ec2 delete-security-group --group-id $sg; done
for s in $PUB1 $PUB2 $PRIV1 $PRIV2; do aws ec2 delete-subnet --subnet-id $s; done
aws ec2 delete-route-table --route-table-id $RT_PUB; aws ec2 delete-route-table --route-table-id $RT_PRIV
aws ec2 detach-internet-gateway --internet-gateway-id $IGW --vpc-id $VPC; aws ec2 delete-internet-gateway --internet-gateway-id $IGW
aws ec2 delete-vpc --vpc-id $VPC
echo "Borrado. El bucket s3://$BUCKET se puede vaciar y borrar desde la consola."
