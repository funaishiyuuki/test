#!/usr/bin/env bash
set -euo pipefail

STACK_NAME="${STACK_NAME:-wireguard-vpn}"
REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-ap-northeast-1}}"

echo "==> Deleting stack: $STACK_NAME ($REGION)"
aws cloudformation delete-stack --region "$REGION" --stack-name "$STACK_NAME"
aws cloudformation wait stack-delete-complete --region "$REGION" --stack-name "$STACK_NAME"
echo "Deleted."
rm -f "$(cd "$(dirname "$0")" && pwd)/out/client.conf" 2>/dev/null || true
