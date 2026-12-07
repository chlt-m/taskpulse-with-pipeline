output "state_bucket_name" {
  description = "S3 bucket name for GitHub Variable TF_STATE_BUCKET and terraform init -backend-config."
  value       = aws_s3_bucket.tfstate.bucket
}

output "state_bucket_arn" {
  description = "ARN of the Terraform remote state S3 bucket."
  value       = aws_s3_bucket.tfstate.arn
}

output "aws_region" {
  description = "AWS region of the remote state bucket."
  value       = var.aws_region
}

output "github_actions_role_arn" {
  description = "IAM Role ARN for GitHub Secret AWS_ROLE_TO_ASSUME."
  value       = aws_iam_role.github_actions.arn
}

output "github_oidc_provider_arn" {
  description = "ARN of the GitHub Actions OIDC provider in this account."
  value       = aws_iam_openid_connect_provider.github.arn
}
