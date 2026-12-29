# GitHub -> API Gateway -> Lambda -> SQS, and the Lambda starts the server.

resource "random_password" "webhook" {
  length  = 40
  special = false
}

resource "aws_sqs_queue" "dead" {
  name                      = "${var.name}-push-failed"
  message_retention_seconds = 1209600
}

resource "aws_sqs_queue" "push" {
  name                       = "${var.name}-push"
  visibility_timeout_seconds = 60
  # Short on purpose: a push that can never be delivered must not
  # keep waking the server forever.
  message_retention_seconds = 3600

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dead.arn
    maxReceiveCount     = 5
  })
}

data "archive_file" "lambda" {
  type        = "zip"
  source_file = "${path.module}/../src/lambda/wake.py"
  output_path = "${path.module}/.build/wake.zip"
}

data "aws_iam_policy_document" "lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "lambda" {
  name               = "${var.name}-wake"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

data "aws_iam_policy_document" "lambda" {
  statement {
    actions   = ["ec2:StartInstances"]
    resources = [aws_instance.jenkins.arn]
  }
  statement {
    actions   = ["sqs:SendMessage", "sqs:GetQueueAttributes"]
    resources = [aws_sqs_queue.push.arn]
  }
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.lambda.arn}:*"]
  }
}

resource "aws_iam_role_policy" "lambda" {
  name   = "wake-jenkins"
  role   = aws_iam_role.lambda.id
  policy = data.aws_iam_policy_document.lambda.json
}

resource "aws_cloudwatch_log_group" "lambda" {
  name              = "/aws/lambda/${var.name}-wake"
  retention_in_days = 14
}

resource "aws_lambda_function" "wake" {
  function_name    = "${var.name}-wake"
  role             = aws_iam_role.lambda.arn
  runtime          = "python3.13"
  handler          = "wake.handler"
  filename         = data.archive_file.lambda.output_path
  source_code_hash = data.archive_file.lambda.output_base64sha256
  timeout          = 9 # GitHub gives up after 10 seconds
  memory_size      = 256

  environment {
    variables = {
      INSTANCE_ID    = aws_instance.jenkins.id
      QUEUE_URL      = aws_sqs_queue.push.url
      WEBHOOK_SECRET = random_password.webhook.result
      WAKE_SECRET    = random_password.wake.result
    }
  }

  depends_on = [aws_cloudwatch_log_group.lambda, aws_iam_role_policy.lambda]
}

resource "aws_apigatewayv2_api" "webhook" {
  name          = "${var.name}-webhook"
  protocol_type = "HTTP"
}

resource "aws_apigatewayv2_integration" "webhook" {
  api_id                 = aws_apigatewayv2_api.webhook.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.wake.invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "webhook" {
  api_id    = aws_apigatewayv2_api.webhook.id
  route_key = "POST /github-webhook"
  target    = "integrations/${aws_apigatewayv2_integration.webhook.id}"
}

# Called by the Cloudflare Worker when you open the Jenkins address.
resource "aws_apigatewayv2_route" "wake" {
  api_id    = aws_apigatewayv2_api.webhook.id
  route_key = "POST /wake"
  target    = "integrations/${aws_apigatewayv2_integration.webhook.id}"
}

resource "aws_apigatewayv2_stage" "webhook" {
  api_id      = aws_apigatewayv2_api.webhook.id
  name        = "$default"
  auto_deploy = true

  default_route_settings {
    throttling_rate_limit  = 5
    throttling_burst_limit = 10
  }
}

resource "aws_lambda_permission" "api" {
  statement_id  = "ApiGateway"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.wake.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.webhook.execution_arn}/*/*"
}

# If a push arrives while the server is shutting down, it cannot be started
# yet. This runs the Lambda again when it is fully stopped.
resource "aws_cloudwatch_event_rule" "stopped" {
  name = "${var.name}-stopped"

  event_pattern = jsonencode({
    source        = ["aws.ec2"]
    "detail-type" = ["EC2 Instance State-change Notification"]
    detail = {
      state         = ["stopped"]
      "instance-id" = [aws_instance.jenkins.id]
    }
  })
}

resource "aws_cloudwatch_event_target" "stopped" {
  rule = aws_cloudwatch_event_rule.stopped.name
  arn  = aws_lambda_function.wake.arn
}

resource "aws_lambda_permission" "events" {
  statement_id  = "EventBridge"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.wake.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.stopped.arn
}
