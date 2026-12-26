#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INFRA="$ROOT/infrastructure/terraform"
if [[ ! -d "$INFRA" ]]; then INFRA="$ROOT/infra"; fi
REGION="$(terraform -chdir="$INFRA" output -raw region)"
CLUSTER="$(terraform -chdir="$INFRA" output -raw cluster_name)"
FRONTEND_REPO="$(terraform -chdir="$INFRA" output -json ecr_urls | python3 -c 'import json,sys; print(json.load(sys.stdin)["frontend"])')"
BACKEND_REPO="$(terraform -chdir="$INFRA" output -json ecr_urls | python3 -c 'import json,sys; print(json.load(sys.stdin)["backend"])')"
RDS_HOST="$(terraform -chdir="$INFRA" output -raw rds_endpoint)"
DB_NAME="$(terraform -chdir="$INFRA" output -raw rds_database)"
DB_USER="$(terraform -chdir="$INFRA" output -raw rds_username)"
DB_PASS="$(terraform -chdir="$INFRA" output -raw rds_password)"
TAG="${IMAGE_TAG:-$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || date +%Y%m%d%H%M%S)}"
ACM_CERTIFICATE_ARN=$(terraform -chdir="$INFRA" output -raw acm_certificate_arn)
SHOP_HOSTNAME=$(terraform -chdir="$INFRA" output -raw shop_hostname)
HOSTED_ZONE_ID=$(terraform -chdir="$INFRA" output -raw hosted_zone_id)
EXTERNAL_DNS_ROLE_ARN=$(terraform -chdir="$INFRA" output -raw external_dns_role_arn)

ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
aws eks update-kubeconfig --region "$REGION" --name "$CLUSTER"

# Install the AWS Load Balancer Controller after EKS is reachable.
helm repo add eks https://aws.github.io/eks-charts >/dev/null 2>&1 || true
helm repo update eks
ALB_ROLE_ARN="$(aws iam get-role --role-name "${CLUSTER}-alb-controller" --query Role.Arn --output text)"
helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  --namespace kube-system \
  --set clusterName="$CLUSTER" \
  --set region="$REGION" \
  --set vpcId="$(terraform -chdir="$INFRA" output -raw vpc_id)" \
  --set serviceAccount.create=true \
  --set serviceAccount.name=aws-load-balancer-controller \
  --set-string serviceAccount.annotations."eks\.amazonaws\.com/role-arn"="$ALB_ROLE_ARN"

# Each helm upgrade regenerates the webhook CA/cert, but running pods keep serving
# the old cert, which makes later Service creates fail with an x509 webhook error.
# Restart so the pods load the current cert, and wait until they are ready.
kubectl -n kube-system rollout restart deployment/aws-load-balancer-controller
kubectl -n kube-system rollout status deployment/aws-load-balancer-controller --timeout=180s

# Install ExternalDNS for automatic Route53 records

HOSTED_ZONE_ID="$(terraform -chdir="$INFRA" output -raw hosted_zone_id 2>/dev/null || true)"
EXTERNAL_DNS_ROLE_ARN="$(terraform -chdir="$INFRA" output -raw external_dns_role_arn)"
DOMAIN_NAME="$(terraform -chdir="$INFRA" output -raw domain_name)"

if [[ -n "$HOSTED_ZONE_ID" && -n "$DOMAIN_NAME" ]]; then

  # ExternalDNS domainFilters must match the hosted zone name (e.g. health-saarthi.com),
  # not the record's hostname (shop.health-saarthi.com), or it finds no zone to update.
  ZONE_NAME="$(aws route53 get-hosted-zone --id "$HOSTED_ZONE_ID" --query 'HostedZone.Name' --output text)"
  ZONE_NAME="${ZONE_NAME%.}"

  helm repo add external-dns \
    https://kubernetes-sigs.github.io/external-dns/

  helm repo update external-dns

  helm upgrade --install external-dns external-dns/external-dns \
    --namespace kube-system \
    --set provider.name=aws \
    --set sources[0]=ingress \
    --set policy=upsert-only \
    --set registry=txt \
    --set txtOwnerId="$CLUSTER" \
    --set "domainFilters[0]=$ZONE_NAME" \
    --set "extraArgs[0]=--aws-zone-type=public" \
    --set "extraArgs[1]=--zone-id-filter=$HOSTED_ZONE_ID" \
    --set serviceAccount.create=true \
    --set serviceAccount.name=external-dns \
    --set-string serviceAccount.annotations."eks\.amazonaws\.com/role-arn"="$EXTERNAL_DNS_ROLE_ARN"

else
  echo "Route53 configuration missing. Skipping ExternalDNS installation."
fi


aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "${ACCOUNT}.dkr.ecr.${REGION}.amazonaws.com"
docker build --platform linux/amd64 -t "$FRONTEND_REPO:$TAG" "$ROOT/frontend"
docker build --platform linux/amd64 -t "$BACKEND_REPO:$TAG" "$ROOT/backend"
docker push "$FRONTEND_REPO:$TAG"
docker push "$BACKEND_REPO:$TAG"
helm upgrade --install shop "$ROOT/helm/shop" --namespace shop --create-namespace \
  --set-string frontendImage="$FRONTEND_REPO:$TAG" \
  --set-string backendImage="$BACKEND_REPO:$TAG" \
  --set-string database.url="postgresql://${DB_USER}:${DB_PASS}@${RDS_HOST}:5432/${DB_NAME}?sslmode=require" \
  --set-string ingress.certificateArn="${ACM_CERTIFICATE_ARN:-}" \
  --set-string ingress.host="${SHOP_HOSTNAME:-}"
kubectl -n shop rollout status deployment/frontend --timeout=180s
kubectl -n shop rollout status deployment/backend --timeout=180s
kubectl -n shop get ingress,svc,pods