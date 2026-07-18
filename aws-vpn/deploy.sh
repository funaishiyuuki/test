#!/usr/bin/env bash
# Deploy WireGuard full-tunnel VPN on AWS (CloudFormation).
set -euo pipefail

STACK_NAME="${STACK_NAME:-wireguard-vpn}"
REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-ap-northeast-1}}"
ALLOWED_CIDR="${ALLOWED_CIDR:-0.0.0.0/0}"
INSTANCE_TYPE="${INSTANCE_TYPE:-t3.micro}"
TEMPLATE_FILE="$(cd "$(dirname "$0")" && pwd)/template.yaml"

need() { command -v "$1" >/dev/null || { echo "missing: $1" >&2; exit 1; }; }
need aws

echo "==> Checking AWS credentials"
aws sts get-caller-identity --region "$REGION" >/dev/null

echo "==> Deploying stack: $STACK_NAME ($REGION)"
aws cloudformation deploy \
  --region "$REGION" \
  --stack-name "$STACK_NAME" \
  --template-file "$TEMPLATE_FILE" \
  --capabilities CAPABILITY_NAMED_IAM \
  --parameter-overrides \
    "AllowedClientCidr=${ALLOWED_CIDR}" \
    "InstanceType=${INSTANCE_TYPE}"

echo "==> Stack outputs"
aws cloudformation describe-stacks \
  --region "$REGION" \
  --stack-name "$STACK_NAME" \
  --query 'Stacks[0].Outputs' \
  --output table

INSTANCE_ID="$(aws cloudformation describe-stacks \
  --region "$REGION" \
  --stack-name "$STACK_NAME" \
  --query "Stacks[0].Outputs[?OutputKey=='InstanceId'].OutputValue" \
  --output text)"

PUBLIC_IP="$(aws cloudformation describe-stacks \
  --region "$REGION" \
  --stack-name "$STACK_NAME" \
  --query "Stacks[0].Outputs[?OutputKey=='PublicIp'].OutputValue" \
  --output text)"

echo "==> Waiting for WireGuard ready on $INSTANCE_ID"
for i in $(seq 1 60); do
  STATUS="$(aws ssm describe-instance-information \
    --region "$REGION" \
    --filters "Key=InstanceIds,Values=${INSTANCE_ID}" \
    --query 'InstanceInformationList[0].PingStatus' \
    --output text 2>/dev/null || echo "None")"
  if [[ "$STATUS" == "Online" ]]; then
    break
  fi
  sleep 5
done

OUT_DIR="$(cd "$(dirname "$0")" && pwd)/out"
mkdir -p "$OUT_DIR"

echo "==> Fetching client.conf via SSM"
COMMAND_ID="$(aws ssm send-command \
  --region "$REGION" \
  --instance-ids "$INSTANCE_ID" \
  --document-name AWS-RunShellScript \
  --parameters 'commands=["test -f /etc/wireguard/READY && sudo cat /etc/wireguard/client.conf"]' \
  --query 'Command.CommandId' \
  --output text)"

for i in $(seq 1 36); do
  INV_STATUS="$(aws ssm get-command-invocation \
    --region "$REGION" \
    --command-id "$COMMAND_ID" \
    --instance-id "$INSTANCE_ID" \
    --query 'Status' \
    --output text 2>/dev/null || echo "Pending")"
  if [[ "$INV_STATUS" == "Success" || "$INV_STATUS" == "Failed" || "$INV_STATUS" == "Cancelled" ]]; then
    break
  fi
  sleep 5
done

aws ssm get-command-invocation \
  --region "$REGION" \
  --command-id "$COMMAND_ID" \
  --instance-id "$INSTANCE_ID" \
  --query 'StandardOutputContent' \
  --output text > "$OUT_DIR/client.conf"

# Ensure Endpoint uses the stack Elastic IP (userdata may race EIP association)
if grep -q '^Endpoint = ' "$OUT_DIR/client.conf"; then
  sed -i "s/^Endpoint = .*/Endpoint = ${PUBLIC_IP}:51820/" "$OUT_DIR/client.conf"
fi

if ! grep -q 'BEGIN\|PrivateKey\|\[Interface\]' "$OUT_DIR/client.conf"; then
  echo "Failed to fetch client.conf. SSM output:" >&2
  cat "$OUT_DIR/client.conf" >&2 || true
  echo "Try again in a minute, or SSM into the instance and: sudo cat /etc/wireguard/client.conf" >&2
  exit 1
fi

chmod 600 "$OUT_DIR/client.conf"
echo
echo "Done."
echo "  Public (egress) IP : $PUBLIC_IP"
echo "  Client config      : $OUT_DIR/client.conf"
echo
echo "Connect (Linux):"
echo "  sudo wg-quick up $OUT_DIR/client.conf"
echo "Then check:"
echo "  curl https://checkip.amazonaws.com"
echo "Expected: $PUBLIC_IP"
echo
echo "Tear down:"
echo "  ./destroy.sh"
