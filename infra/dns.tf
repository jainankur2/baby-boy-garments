# The ALB is created asynchronously by AWS Load Balancer Controller after
# Kubernetes Ingress is applied. Create the Route 53 alias after deployment
# using the ALB DNS name and canonical hosted zone ID shown by kubectl.
