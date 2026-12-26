output "cluster_name" { value = aws_eks_cluster.main.name }
output "region" { value = var.region }
output "vpc_id" { value = aws_vpc.main.id }
output "public_subnet_ids" { value = aws_subnet.public[*].id }
output "private_app_subnet_ids" { value = aws_subnet.app[*].id }
output "private_db_subnet_ids" { value = aws_subnet.db[*].id }
output "ecr_urls" { value = { for k, v in aws_ecr_repository.app : k => v.repository_url } }
output "images_bucket" { value = aws_s3_bucket.images.id }
output "rds_endpoint" { value = aws_db_instance.main.address }
output "rds_port" { value = aws_db_instance.main.port }
output "rds_database" { value = var.db_name }
output "rds_username" { value = var.db_username }
output "rds_password" {
  value     = random_password.db.result
  sensitive = true
}

output "hosted_zone_id" {
  value = var.hosted_zone_id
}

output "domain_name" {
  value = var.domain_name
}

output "alb_controller_role_arn" {
  value = aws_iam_role.alb_controller.arn
}

output "acm_certificate_arn" {
  description = "ACM certificate ARN used by the ALB"
  value       = var.acm_certificate_arn
}

output "shop_hostname" {
  description = "E-commerce website hostname"
  value       = var.domain_name
}

output "external_dns_role_arn" {
  value = aws_iam_role.external_dns.arn
}