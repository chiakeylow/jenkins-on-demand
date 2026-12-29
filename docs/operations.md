# Operations

## Good to know

- A running, queued, or waiting-for-input build keeps the server on. Put a timeout in each
  pipeline: `options { timeout(time: 1, unit: 'HOURS') }`
- A Jenkins page open and visible in your browser also counts as use.
- Jenkins timer (cron) jobs do not run while the server is off.
- After changing `idle_minutes`, run `terraform apply`. It works from the next start.
- Changes in `src/server/` and `terraform/templates/` do not reach a server that already exists.
- `terraform destroy` deletes the disk and all Jenkins data. Make an image of the server first.
  After a new apply, the webhook URL and secret are different.
- If Cloudflare is not working, `./scripts/open-jenkins.sh` opens Jenkins on
  http://localhost:8080.

## Problems

| Problem | Check |
|---|---|
| Push did nothing | GitHub > Webhooks > Recent Deliveries, then the Lambda log `/aws/lambda/jenkins-wake` |
| Server started, no build | On the server: `sudo journalctl -u jenkins-agent` |
| Page stays on "starting" | On the server: `sudo journalctl -u jenkins-tunnel -u jenkins` |
| First install failed | On the server: `/var/log/cloud-init-output.log` |

To get on the server: `aws ssm start-session --target <instance_id>`
