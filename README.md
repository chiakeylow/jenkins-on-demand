# Jenkins on demand

Jenkins on AWS that is off until you need it. A GitHub push or a visit to its web address
starts it. After 30 minutes with no build and no user, it stops.

![How Cloudflare and AWS work together](docs/how-it-works.gif)

```mermaid
flowchart LR
  push[GitHub push] --> api[API Gateway] --> fn[Lambda]
  fn --> queue[SQS queue] --> jenkins
  fn -->|starts| jenkins[EC2: Jenkins]
  you[You] --> login[Cloudflare login] --> worker[Worker]
  worker -->|on| tunnel[Tunnel] --> jenkins
  worker -->|off: wake| api
  jenkins -->|30 min idle| off[Stops itself]
```

- **Low cost:** you mostly pay for the disk while it is off.
- **No open ports:** the server connects out through a Cloudflare Tunnel.
- **No lost pushes:** they wait in a queue for up to 1 hour while the server starts.

## Quick start

You need Terraform 1.10+, an AWS account, and a domain on Cloudflare.

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # your domain and email
cp backend.hcl.example backend.hcl             # your S3 state bucket
export CLOUDFLARE_API_TOKEN=...
terraform init -backend-config=backend.hcl
terraform plan
terraform apply
```

Full steps, with the Cloudflare permissions and the GitHub webhook: [docs/setup.md](docs/setup.md).
Problems and limits: [docs/operations.md](docs/operations.md).

## Folders

| Folder | What is inside |
|---|---|
| `terraform/` | All AWS and Cloudflare resources |
| `src/lambda/` | Checks GitHub pushes and starts the server |
| `src/worker/` | "Jenkins is starting" page |
| `src/server/` | Runs on the server: delivers pushes, powers off when idle |
| `scripts/` | Backup way to open Jenkins without Cloudflare |
| `tests/` | Tests, no AWS account needed |

## Tests

```bash
python3 -m unittest discover -s tests
node --test tests/worker.test.mjs
```

## Security

- Never commit `*.tfstate`, `terraform.tfvars` or `backend.hcl`. The state contains the tunnel
  token and webhook secrets. `.gitignore` blocks these files.
- If a secret is ever pushed, replace it. Deleting the file is not enough.
- In Jenkins, do not build pull requests from forks of public repos: a stranger's code would
  run on your server.
