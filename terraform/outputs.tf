output "webhook_url" {
  description = "Payload URL for the GitHub webhook"
  value       = "${aws_apigatewayv2_api.webhook.api_endpoint}/github-webhook"
}

output "webhook_secret" {
  description = "Secret for the GitHub webhook"
  value       = random_password.webhook.result
  sensitive   = true
}

output "instance_id" {
  value = aws_instance.jenkins.id
}

output "region" {
  value = var.region
}

output "jenkins_url" {
  value = "https://${var.jenkins_hostname}"
}
