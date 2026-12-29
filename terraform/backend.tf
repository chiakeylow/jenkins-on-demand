# State is kept in S3, never in Git. The bucket name comes from backend.hcl:
#   terraform init -backend-config=backend.hcl
terraform {
  backend "s3" {}
}
