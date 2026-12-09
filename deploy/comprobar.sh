#!/bin/bash
# Estado de los targets y pruebas rápidas contra el ALB
source infra.env; export AWS_DEFAULT_REGION=us-east-1
for tg in $TG_FE $TG_BE; do
  aws elbv2 describe-target-health --target-group-arn $tg --query 'TargetHealthDescriptions[].[Target.Id,TargetHealth.State]' --output text
done
curl -s http://$ALB_DNS/instance.json; echo
curl -s http://$ALB_DNS/api/health; echo
