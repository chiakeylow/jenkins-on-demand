data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
}

data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "server" {
  name               = "${var.name}-server"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

# Lets you connect with Session Manager, and read the idle setting.
resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.server.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

data "aws_iam_policy_document" "server" {
  statement {
    actions   = ["sqs:ReceiveMessage", "sqs:DeleteMessage"]
    resources = [aws_sqs_queue.push.arn]
  }
}

resource "aws_iam_role_policy" "server" {
  name   = "read-push-queue"
  role   = aws_iam_role.server.id
  policy = data.aws_iam_policy_document.server.json
}

resource "aws_iam_instance_profile" "server" {
  name = "${var.name}-server"
  role = aws_iam_role.server.name
}

# Read at each boot, so a new value works after the next stop/start.
resource "aws_ssm_parameter" "idle_minutes" {
  name  = "/${var.name}/idle_minutes"
  type  = "String"
  value = tostring(var.idle_minutes)
}

resource "aws_instance" "jenkins" {
  ami                    = data.aws_ami.al2023.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.this.id
  vpc_security_group_ids = [aws_security_group.jenkins.id]
  iam_instance_profile   = aws_iam_instance_profile.server.name

  # The server powers itself off. "stop" keeps the disk.
  instance_initiated_shutdown_behavior = "stop"

  user_data = templatefile("${path.module}/templates/user_data.sh.tftpl", {
    region         = var.region
    queue_url      = aws_sqs_queue.push.url
    idle_parameter = aws_ssm_parameter.idle_minutes.name
    tunnel_param   = aws_ssm_parameter.tunnel_token.name
    agent_b64      = filebase64("${path.module}/../src/server/jenkins_agent.py")
    groovy_b64     = filebase64("${path.module}/../src/server/busy_status.groovy")
  })

  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = var.disk_gb
    encrypted   = true
  }

  tags = { Name = var.name }

  # Never rebuild the server (and lose Jenkins data) because of a newer
  # AMI or an edited install script.
  lifecycle {
    ignore_changes = [ami, user_data]
  }

  depends_on = [
    aws_route_table_association.this,
    aws_iam_role_policy.server,
    aws_iam_role_policy_attachment.ssm,
  ]
}
