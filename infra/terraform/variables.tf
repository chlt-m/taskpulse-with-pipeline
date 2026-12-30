# GitHub Settings > Secrets and variables > Actions
# Required Secrets:
#   AWS_ROLE_TO_ASSUME                 = Bootstrap output github_actions_role_arn
#   TF_VAR_allowed_ssh_cidr            = your public IPv4 with /32, e.g. 203.0.113.10/32
#   TF_VAR_ec2_key_name                = existing EC2 Key Pair name (not the .pem file)
# Required Variables:
#   TF_STATE_BUCKET                    = Bootstrap output state_bucket_name (used by backend.tf)
#   TF_VAR_backup_bucket_name          = globally unique bucket name for database backups
# Optional Secret: TF_VAR_allowed_admin_cidr = only if opening Jenkins port 8080
# Optional Variable: TF_VAR_availability_zone = pin the EC2 subnet AZ
# Optional Variable: TF_VAR_ec2_ami_id = pin a specific Ubuntu 24.04 AMI ID
# All variables below with defaults can be omitted from GitHub settings.
# Names and sources above are mapped explicitly in .github/workflows/terraform.yml.

variable "aws_region" {
  description = "AWS region for the provider. Defaults to ap-southeast-1; the workflow and S3 backend also use this region."
  type        = string
  default     = "ap-southeast-1"
}

variable "project_name" {
  description = "Project prefix for resource names and tags. Defaults to taskpulse; not passed as a GitHub Actions input."
  type        = string
  default     = "taskpulse"
}

variable "environment" {
  description = "Host environment tag. Defaults to shared; not passed as a GitHub Actions input."
  type        = string
  default     = "shared"
}

variable "allowed_ssh_cidr" {
  description = "Required. Set GitHub Secret TF_VAR_allowed_ssh_cidr to the trusted public IPv4 CIDR for SSH, usually YOUR_PUBLIC_IP/32."
  type        = string
  sensitive   = true
}

variable "allowed_admin_cidr" {
  description = "Optional. Set GitHub Secret TF_VAR_allowed_admin_cidr only to allow direct Jenkins access on port 8080; leave unset to use an SSH tunnel."
  type        = string
  default     = null
  nullable    = true
  sensitive   = true
}

variable "ec2_key_name" {
  description = "Required. Set GitHub Secret TF_VAR_ec2_key_name to the name of an existing EC2 Key Pair in the deployment region; this is not the .pem file."
  type        = string
  sensitive   = true
}

variable "ec2_ami_id" {
  description = "Optional. Ubuntu 24.04 AMI ID for the EC2 host. Defaults to the current pinned AMI in ap-southeast-1."
  type        = string
  default     = "ami-0058c0539f9c54f54"
}

variable "availability_zone" {
  description = "Optional. Set GitHub Variable TF_VAR_availability_zone to pin the subnet AZ (e.g. ap-southeast-1a); unset selects the first sorted default-VPC subnet."
  type        = string
  default     = null
  nullable    = true
}

variable "instance_type" {
  description = "EC2 instance type for the k3s, Jenkins, and monitoring host. Defaults to t3.large; not passed as a GitHub Actions input."
  type        = string
  default     = "t3.large"
}

variable "root_volume_size" {
  description = "Root gp3 EBS volume size in GiB. Defaults to 40; not passed as a GitHub Actions input."
  type        = number
  default     = 80
}

variable "backup_bucket_name" {
  description = "Required. Set GitHub Variable TF_VAR_backup_bucket_name to a globally unique S3 bucket name for PostgreSQL backups."
  type        = string
}

variable "backup_retention_days" {
  description = "Number of days to retain PostgreSQL backup objects in S3. Defaults to 30; not passed as a GitHub Actions input."
  type        = number
  default     = 30
}

variable "ssm_parameter_prefix" {
  description = "AWS SSM Parameter Store path prefix readable by EC2/ESO, without a trailing slash. Defaults to /taskpulse; not passed as a GitHub Actions input."
  type        = string
  default     = "/taskpulse"
}
