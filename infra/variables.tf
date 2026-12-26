variable "name" {
  type    = string
  default = "baby-garments"
}
variable "region" {
  type    = string
  default = "ap-south-1"
}
variable "kubernetes_version" {
  type    = string
  default = "1.37"
}
variable "vpc_cidr" {
  type    = string
  default = "10.0.0.0/16"
}
variable "api_public_access_cidrs" {
  description = "Public IP CIDRs allowed to reach the EKS Kubernetes API. Set to your /32; use [] for private-only endpoint access (requires VPN, bastion, or another private path)."
  type        = list(string)
  default     = ["127.0.0.1/32"]
}
variable "db_instance_class" {
  type    = string
  default = "db.t3.micro"
}
variable "db_name" {
  type    = string
  default = "shop"
}
variable "db_username" {
  type    = string
  default = "shopadmin"
}
variable "domain_name" {
  description = "Optional DNS hostname such as shop.example.com."
  type        = string
  default     = ""
}
variable "hosted_zone_id" {
  description = "Optional Route 53 hosted zone ID; DNS alias is created manually after the ALB exists."
  type        = string
  default     = ""
}
variable "acm_certificate_arn" {
  description = "Optional ACM certificate ARN in the same region as the ALB."
  type        = string
  default     = ""
}
variable "create_nat_gateway" {
  type    = bool
  default = true
}