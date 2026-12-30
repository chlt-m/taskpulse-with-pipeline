resource "aws_security_group" "k3s_host" {
  name        = "${local.name_prefix}-k3s-sg"
  description = "Security group for TaskPulse k3s, ingress-nginx, and optional Jenkins admin access"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "${local.name_prefix}-k3s-sg"
  }
}

# SSH restricted to your IP
resource "aws_vpc_security_group_ingress_rule" "ssh" {
  security_group_id = aws_security_group.k3s_host.id
  description       = "SSH access from allowed CIDR"
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = var.allowed_ssh_cidr
}

# ingress-nginx HTTP/HTTPS (including cert-manager HTTP-01 challenges)
resource "aws_vpc_security_group_ingress_rule" "http" {
  security_group_id = aws_security_group.k3s_host.id
  description       = "HTTP traffic for ingress-nginx (uat/prod)"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_ingress_rule" "https" {
  security_group_id = aws_security_group.k3s_host.id
  description       = "HTTPS traffic for ingress-nginx (uat/prod)"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}

# Jenkins UI (optional: created only when allowed_admin_cidr is provided)
resource "aws_vpc_security_group_ingress_rule" "jenkins_admin" {
  count = nonsensitive(var.allowed_admin_cidr != null) ? 1 : 0

  security_group_id = aws_security_group.k3s_host.id
  description       = "Direct Jenkins access from allowed admin CIDR"
  ip_protocol       = "tcp"
  from_port         = 8080
  to_port           = 8080
  cidr_ipv4         = var.allowed_admin_cidr
}

# Allow all outbound traffic (Docker Hub, GitHub, apt, Helm, AWS APIs)
resource "aws_vpc_security_group_egress_rule" "all_outbound" {
  security_group_id = aws_security_group.k3s_host.id
  description       = "Allow all outbound traffic"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}
