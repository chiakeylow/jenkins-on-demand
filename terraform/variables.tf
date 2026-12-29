variable "region" {
  description = "AWS region"
  type        = string
  default     = "ap-southeast-1"
}

variable "name" {
  description = "Prefix for all resource names"
  type        = string
  default     = "jenkins"
}

variable "instance_type" {
  description = "Must be x86_64. Use t3.large (8 GB) or bigger for heavy builds such as Android"
  type        = string
  default     = "t3.medium"
}

variable "disk_gb" {
  description = "Disk size. It keeps all Jenkins data while the server is off"
  type        = number
  default     = 30
}

variable "idle_minutes" {
  description = "Stop the server after this many minutes with no build and no user"
  type        = number
  default     = 30

  validation {
    condition     = var.idle_minutes >= 5
    error_message = "Use at least 5 minutes, so Jenkins has time to start."
  }
}

variable "cloudflare_zone" {
  description = "Your domain in Cloudflare, for example example.com"
  type        = string
}

variable "jenkins_hostname" {
  description = "Address of Jenkins, for example cicd.example.com"
  type        = string

  validation {
    condition     = endswith(var.jenkins_hostname, ".${var.cloudflare_zone}")
    error_message = "jenkins_hostname must be a subdomain of cloudflare_zone."
  }
}

variable "allowed_emails" {
  description = "Only these emails can log in to the Jenkins address"
  type        = list(string)

  validation {
    condition     = length(var.allowed_emails) > 0
    error_message = "Add at least one email."
  }
}
