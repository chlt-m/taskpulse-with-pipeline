# Shared data sources for the TaskPulse EC2/k3s infrastructure (Milestone 2)

data "aws_caller_identity" "current" {}

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }

  dynamic "filter" {
    for_each = var.availability_zone != null ? [var.availability_zone] : []
    content {
      name   = "availability-zone"
      values = [filter.value]
    }
  }
}

locals {
  name_prefix = "${var.project_name}-${var.environment}"
  # Sorted so plan/apply stays on the same subnet across runs
  selected_subnet_id = sort(data.aws_subnets.default.ids)[0]
}
