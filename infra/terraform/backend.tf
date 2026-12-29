# S3 remote state backend (Milestone 2)
# Prerequisite: Create the state bucket once via ./bootstrap/ (or AWS Console).
# Pass the bucket name during `terraform init` without hardcoding it in Git:
#   terraform init -backend-config="bucket=<YOUR_TFSTATE_BUCKET>"
terraform {
  backend "s3" {
    key          = "taskpulse/infra/terraform.tfstate"
    region       = "ap-southeast-1"
    encrypt      = true
    use_lockfile = true
  }
}
