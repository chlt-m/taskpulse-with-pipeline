output "ec2_instance_id" {
  description = "EC2 instance ID of the k3s host."
  value       = aws_instance.k3s_host.id
}

output "ec2_public_ip" {
  description = "Public IPv4 address of the EC2 host."
  value       = aws_instance.k3s_host.public_ip
}

output "ec2_public_dns" {
  description = "Public DNS hostname of the EC2 host."
  value       = aws_instance.k3s_host.public_dns
}

output "security_group_id" {
  description = "Security group ID attached to the EC2 host."
  value       = aws_security_group.k3s_host.id
}

output "backup_bucket_name" {
  description = "S3 bucket name for PostgreSQL backups."
  value       = aws_s3_bucket.db_backups.bucket
}

output "backup_bucket_arn" {
  description = "S3 bucket ARN for PostgreSQL backups."
  value       = aws_s3_bucket.db_backups.arn
}

output "iam_role_arn" {
  description = "IAM Role ARN attached to the EC2 instance profile."
  value       = aws_iam_role.ec2_role.arn
}

output "ssm_parameter_prefix" {
  description = "SSM Parameter Store prefix permitted for ESO."
  value       = var.ssm_parameter_prefix
}

output "ssh_command_hint" {
  description = "Example SSH command (replace path to your .pem key)."
  value       = "ssh -i ~/.ssh/<your-key>.pem ubuntu@${aws_instance.k3s_host.public_ip}"
}
