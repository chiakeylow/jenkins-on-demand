# Setup

## 1. Prepare

- Terraform 1.10+ and AWS credentials that can create EC2, VPC, IAM, Lambda, SQS, API Gateway,
  EventBridge and SSM resources.
- AWS CLI v2 with the Session Manager plugin, to read the first Jenkins password.
  On Windows, run the script in Git Bash or WSL.
- Cloudflare Zero Trust turned on: dashboard > Zero Trust > choose a team name and the Free plan.
  Check that the "One-time PIN" login method is there.
- A Cloudflare API token (My Profile > API Tokens > Custom token):
  - Account: Cloudflare Tunnel Edit, Access: Apps and Policies Edit, Workers Scripts Edit
  - Zone (your domain): Zone Read, DNS Edit, Workers Routes Edit

## 2. Create the state bucket (one time)

Bucket names are global, so choose your own. In `us-east-1`, leave out
`--create-bucket-configuration`.

```bash
BUCKET=your-terraform-state-bucket
REGION=ap-southeast-1
aws s3api create-bucket --bucket "$BUCKET" --region "$REGION" \
  --create-bucket-configuration LocationConstraint="$REGION"
aws s3api put-bucket-versioning --bucket "$BUCKET" \
  --versioning-configuration Status=Enabled
```

## 3. Apply

Follow the quick start in the [README](../README.md), then wait about 5 minutes for the first install.
Commit the `.terraform.lock.hcl` file that `terraform init` creates.

## 4. First login

1. From the main folder, `./scripts/open-jenkins.sh password` shows the first admin password.
2. Open your Jenkins address and log in with the code sent to your email.
3. Enter the password and choose "Install suggested plugins". Keep the Jenkins URL it suggests.

## 5. GitHub webhook

For each repo that Jenkins builds: Settings > Webhooks > Add webhook.

- Payload URL: `terraform output -raw webhook_url`. Do not use the Jenkins address, because
  GitHub cannot pass the login.
- Content type: `application/json`
- Secret: `terraform output -raw webhook_secret`
- Events: just the push event

Do not set a webhook secret inside Jenkins. The Lambda already checks it.

In the Jenkins job, turn on "GitHub hook trigger for GITScm polling" and run it once by hand.
A Multibranch Pipeline needs no trigger setting.
