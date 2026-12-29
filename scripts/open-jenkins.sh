#!/usr/bin/env bash
# Start Jenkins if it is off, then open it on http://localhost:8080
set -euo pipefail
cd "$(dirname "$0")/../terraform"

ID=$(terraform output -raw instance_id)
AWS_REGION=$(terraform output -raw region)
export AWS_REGION

state() {
  aws ec2 describe-instances --instance-ids "$ID" \
    --query 'Reservations[0].Instances[0].State.Name' --output text
}

if [ "$(state)" = "stopping" ]; then
  echo "Jenkins is shutting down, waiting..."
  aws ec2 wait instance-stopped --instance-ids "$ID"
fi

echo "Starting Jenkins..."
aws ec2 start-instances --instance-ids "$ID" >/dev/null
aws ec2 wait instance-running --instance-ids "$ID"

online() {
  aws ssm describe-instance-information --filters "Key=InstanceIds,Values=$ID" \
    --query 'InstanceInformationList[0].PingStatus' --output text
}
for _ in $(seq 60); do
  [ "$(online)" = "Online" ] && break
  sleep 5
done

if [ "${1:-}" = "password" ]; then
  exec aws ssm start-session --target "$ID" \
    --document-name AWS-StartInteractiveCommand \
    --parameters '{"command":["sudo cat /var/lib/jenkins/secrets/initialAdminPassword"]}'
fi

echo "Open http://localhost:8080 (after a cold start, wait 1-2 minutes and refresh)"
echo "Press Ctrl+C to disconnect."
exec aws ssm start-session --target "$ID" \
  --document-name AWS-StartPortForwardingSession \
  --parameters '{"portNumber":["8080"],"localPortNumber":["8080"]}'
