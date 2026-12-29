variable "aws_region" {
  description = "AWS region for the Terraform remote state bucket."
  type        = string
  default     = "ap-southeast-1"
}

variable "project_name" {
  description = "Project name used for resource tagging."
  type        = string
  default     = "taskpulse"
}

variable "state_bucket_name" {
  description = "Globally unique S3 bucket name for Terraform remote state."
  type        = string
}

variable "github_repository" {
  description = "GitHub repository allowed to assume the OIDC role (format: owner/name)."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must be in the form owner/name."
  }
}
