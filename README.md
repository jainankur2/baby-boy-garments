# Baby Garments E-commerce — AWS EKS learning project

A deliberately small learning environment built with **raw Terraform AWS resources** (no VPC/EKS community modules). The design has a public ALB, private EKS worker nodes, and Amazon RDS PostgreSQL in isolated private DB subnets.

> Learning lab, not production-ready. Review costs and security settings before applying. `terraform.tfstate` contains sensitive infrastructure data and the generated database password; never commit state or plan files.

## Architecture

![AWS EKS three-tier architecture](docs/architecture.png)

```mermaid
flowchart TB
  U[Customer browser] --> DNS[Route 53 - optional DNS alias]
  DNS --> ALB[Internet-facing ALB - public subnets]
  subgraph VPC[AWS VPC 10.0.0.0/16]
    IGW[Internet Gateway]
    subgraph PUB[Public subnets - AZ A and AZ B]
      ALB
      NAT[NAT Gateway - single AZ for lab]
    end
    subgraph APP[Private application subnets - AZ A and AZ B]
      EKS[EKS control plane]
      NODES[Managed node group - private EC2 workers]
      FE[React / Nginx pods]
      API[FastAPI pods]
      EKS --- NODES
      NODES --- FE
      NODES --- API
    end
    subgraph DATA[Isolated private DB subnets - AZ A and AZ B]
      RDS[(RDS PostgreSQL - private)]
    end
    ALB -->|Ingress / IP targets| FE
    FE -->|/api proxy| API
    API -->|TCP 5432| RDS
    APP -->|Outbound| NAT
    NAT --> IGW
  end
  ECR[Amazon ECR] -. image pulls .-> NODES
  S3[Private S3 bucket] -. reserved for product images .-> API
  CI[GitLab CI or local deploy script] --> ECR
  CI -->|Helm| EKS
```

The editable Mermaid source is also in `docs/architecture.mmd`.

### Network layout

| Tier | AZ A | AZ B | Route |
|---|---|---|---|
| Public | `10.0.1.0/24` | `10.0.2.0/24` | Internet Gateway |
| Private app | `10.0.11.0/24` | `10.0.12.0/24` | Single NAT Gateway (optional) |
| Isolated DB | `10.0.21.0/24` | `10.0.22.0/24` | No default internet route |

- ALB is internet-facing and is placed by AWS Load Balancer Controller into the two public subnets using subnet role tags.
- EKS managed nodes are placed only in the private application subnets and have no public IPs.
- EKS API private endpoint is enabled. Public API endpoint is also enabled and should be restricted to your workstation public IP `/32` in `api_public_access_cidrs`. Use `[]` only after arranging private administrative connectivity (VPN, bastion, or SSM-based path).
- RDS is `publicly_accessible = false`, uses the isolated DB subnets, and accepts TCP/5432 only from the EKS cluster security group.
- One NAT Gateway keeps the lab cheaper than one NAT per AZ, but it is a single-AZ dependency and incurs hourly/data processing charges. Set `create_nat_gateway = false` only if you have another path for private nodes to reach required AWS/public endpoints; otherwise image pulls and add-on downloads may fail.

## What Terraform creates

All AWS infrastructure is declared as individual resources in `infra/`:

- VPC, six subnets, IGW, route tables, one optional NAT Gateway and EIPs.
- EKS cluster and managed node group in private subnets.
- IAM roles and policy attachments for EKS and worker nodes.
- RDS PostgreSQL instance, DB subnet group, generated password and restrictive security group.
- Two ECR repositories and a private, encrypted S3 bucket.
- EKS OIDC provider, IAM role/policy for AWS Load Balancer Controller, and Helm installation of the controller.

No official Terraform VPC/EKS modules are used. The AWS Load Balancer Controller IAM role and policy are created as raw Terraform resources. The controller Helm chart is installed by the deployment script after the EKS API is available; this avoids Terraform provider bootstrap/cycle issues on first apply.

## Prerequisites

On your workstation or deployment runner:

1. AWS CLI v2, Terraform `>= 1.6`, kubectl, Helm 3, Docker, Git and Python 3.
2. AWS credentials configured for an account allowed to create VPC, EC2, EKS, IAM, RDS, ECR, S3, ELB, Route 53 (if used) and CloudFormation-related service-linked roles.
3. Docker must be able to build Linux containers and push to ECR.
4. Your workstation public IP in CIDR notation, for example `203.0.113.10/32`.

The default Kubernetes version is 1.37, currently listed by AWS in standard support as of December 2026. Check the [AWS EKS Kubernetes version lifecycle documentation](https://docs.aws.amazon.com/eks/latest/userguide/kubernetes-versions.html) before provisioning because supported versions change over time.

## 1. Configure Terraform

```bash
cd infra
cp terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars`:

```hcl
name                    = "baby-garments-lab"
region                  = "ap-south-1"
kubernetes_version      = "1.37"
api_public_access_cidrs = ["YOUR_PUBLIC_IP/32"]
db_instance_class       = "db.t3.micro"
create_nat_gateway      = true
```

Use a real public IP `/32`; do not leave `0.0.0.0/0` for the Kubernetes API in a shared or long-lived environment. Check the supported EKS version in your region. The DB password is generated by Terraform and stored in Terraform state, so protect the state file and use an encrypted remote backend with locking for team use.

## 2. Provision AWS infrastructure

```bash
terraform init
terraform fmt -recursive
terraform validate
terraform plan -out=tfplan
terraform apply tfplan
```

Provisioning takes several minutes. EKS, managed nodes, RDS and the NAT Gateway may take longer. Terraform creates the AWS infrastructure and controller IAM role. The deployment script later connects to EKS and installs the controller using Helm.

After apply:

```bash
aws eks update-kubeconfig --region ap-south-1 --name baby-garments-lab
kubectl get nodes -o wide
kubectl get pods -n kube-system
terraform output
```

Worker node `EXTERNAL-IP` should be `<none>`; nodes should have private addresses. Confirm the RDS endpoint is private and the DB instance is not publicly accessible in the RDS console.

## 3. Build and deploy the application

From the project root:

```bash
chmod +x scripts/deploy.sh
bash scripts/deploy.sh
```

The script:

1. Reads cluster, ECR and RDS outputs from Terraform.
2. Installs AWS Load Balancer Controller using the IAM role created by Terraform.
3. Updates kubeconfig.
4. Authenticates Docker to ECR.
5. Builds and pushes frontend and backend images.
6. Installs/upgrades the `shop` Helm release in the `shop` namespace.
7. Injects the RDS connection URL into a Kubernetes Secret and waits for deployments.

Optional variables:

```bash
export IMAGE_TAG="dev-001"
export SHOP_HOSTNAME="shop.example.com"
export ACM_CERTIFICATE_ARN="arn:aws:acm:ap-south-1:123456789012:certificate/xxxx"
bash scripts/deploy.sh
```

For HTTPS, request/validate an ACM certificate in the **same region as the ALB** before deploying and set `ACM_CERTIFICATE_ARN`. The ingress controller creates the internet-facing ALB after the Ingress resource is installed.

## 4. Find the ALB and test the site

```bash
kubectl -n shop get ingress
kubectl -n shop get pods,svc
kubectl -n shop logs deploy/backend
```

Wait until the Ingress `ADDRESS` field contains an ALB hostname. Open that hostname in a browser using `http://` (or `https://` if an ACM certificate was configured). The frontend is served by Nginx; `/api/*` is reverse-proxied to the FastAPI service. Try browsing the sample products and placing a demo order. The order API stores order records in RDS.

## 5. Optional Route 53 DNS

The ALB is created asynchronously by the AWS Load Balancer Controller, after Terraform has completed. Therefore the DNS alias is intentionally a post-deployment step:

1. Copy the ALB hostname from `kubectl -n shop get ingress`.
2. In Route 53, open the public hosted zone for your domain and create an **A — Alias** record for the desired hostname (for example `shop.example.com`).
3. Choose Alias to Application and Classic Load Balancer, select the ALB in `ap-south-1`, and save. Or use the AWS CLI `change-resource-record-sets` with the ALB DNS name and its canonical hosted zone ID.
4. If you set `SHOP_HOSTNAME`, ensure it matches the hostname in the Ingress rule.

DNS and HTTPS are optional; the ALB DNS hostname is enough for the initial lab test.

## 6. Useful validation and troubleshooting

```bash
kubectl get nodes -o wide
kubectl -n shop get deploy,pods,svc,ingress
kubectl -n kube-system get deploy aws-load-balancer-controller
kubectl -n kube-system logs deploy/aws-load-balancer-controller --tail=100
kubectl -n shop logs deploy/backend --tail=100
aws rds describe-db-instances --db-instance-identifier baby-garments-lab-postgres --query 'DBInstances[0].[PubliclyAccessible,Endpoint.Address,DBSubnetGroup.Subnets[*].SubnetAvailabilityZone.Name]'
```

Common issues:

- **Nodes NotReady / ECR pulls time out:** verify NAT Gateway, private route tables, node IAM policies and subnet routing.
- **ALB not created:** verify controller pods, IRSA role annotation, controller IAM policy, public subnet tags `kubernetes.io/role/elb=1`, and Ingress events (`kubectl -n shop describe ingress shop`).
- **RDS connection timeout:** check RDS SG inbound 5432 source (EKS cluster SG), DB status, DB endpoint and credentials. DB subnets intentionally have no internet route.
- **Cannot reach EKS API:** confirm your current public IP is included in `api_public_access_cidrs`; if using private-only API access, run kubectl from inside the VPC network.
- **Ingress shows no hostname:** inspect AWS Load Balancer Controller logs and Ingress events; allow a few minutes for ALB provisioning.

## 7. Destroy resources to stop charges

Delete the Kubernetes release first, then destroy Terraform resources:

```bash
helm uninstall shop -n shop || true
terraform -chdir=infra destroy
```

Run the destroy command from the project root, or `cd infra` and run `terraform destroy`. Verify the EKS cluster, NAT Gateway, ALB, RDS instance, EIPs, ECR repositories and S3 bucket are removed. The S3 bucket and ECR repositories are configured for Terraform deletion; `force_destroy` means stored objects/images can be permanently deleted.

## Important limitations and production hardening

- One NAT Gateway is used for lab cost control, not high availability. Production generally uses NAT per AZ or VPC endpoints where appropriate.
- One small managed node group and a single-AZ `db.t3.micro` RDS instance are for learning, not production. Increase capacity and use Multi-AZ RDS for production.
- EKS API public access is enabled but must be restricted to trusted CIDRs. A private-only endpoint requires private admin access.
- The RDS password is present in Terraform state and passed into a Kubernetes Secret through Helm values. For production, use Secrets Manager/External Secrets or the Secrets Store CSI driver, encrypted remote state, and a stronger secret lifecycle.
- S3 is private and encrypted but the sample API does not yet upload product images. Add IRSA for the application service account and a narrowly scoped S3 policy before implementing uploads.
- Add TLS, WAF, backups, alerting, CloudWatch Container Insights, pod disruption budgets, autoscaling and security scanning before production use.
- This configuration is a learning starter. Run `terraform fmt` and `terraform validate`, inspect the plan, and test in a disposable AWS account before relying on it.
