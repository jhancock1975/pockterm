#!/bin/bash
# Tears down the Pockterm App Review demo SSH host. Run AFTER the app is approved.
# Written by scripts/provision-demo-host.sh on 2026-12-12.
#
# NEVER put AWS credentials in this file. It authenticates from the ambient AWS
# CLI config (~/.aws/credentials, outside the repo) — no keys, no --profile, no
# exported AWS_ACCESS_KEY_ID/AWS_SECRET_ACCESS_KEY. This repository is PUBLIC.
# scripts/routine-update checks this file explicitly and fails if that changes.
set -e
export AWS_PAGER=""
REGION=us-east-1
aws ec2 terminate-instances --region $REGION --instance-ids i-089cc76cbf8eabf4f
aws ec2 wait instance-terminated --region $REGION --instance-ids i-089cc76cbf8eabf4f
aws ec2 release-address --region $REGION --allocation-id eipalloc-06c88b3fc5e345700
aws ec2 delete-security-group --region $REGION --group-id sg-0225da4ca92b877e0 2>/dev/null || true
echo "demo host torn down."
