resource "aws_instance" "k3s_host" {
  ami                         = var.ec2_ami_id
  instance_type               = var.instance_type
  subnet_id                   = local.selected_subnet_id
  vpc_security_group_ids      = [aws_security_group.k3s_host.id]
  iam_instance_profile        = aws_iam_instance_profile.ec2_profile.name
  key_name                    = var.ec2_key_name
  associate_public_ip_address = true

  # Enforce IMDSv2 while allowing hop_limit=2 so Pods (e.g. ESO) on k3s can use the Instance Profile
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_volume_size
    encrypted             = true
    delete_on_termination = true
  }

  tags = {
    Name = "${local.name_prefix}-k3s-host"
  }
}

resource "aws_eip" "k3s_host" {
  domain   = "vpc"
  instance = aws_instance.k3s_host.id

  tags = {
    Name = "${local.name_prefix}-eip"
  }
}