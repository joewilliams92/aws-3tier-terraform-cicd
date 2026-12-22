#!/usr/bin/env bash

set -euo pipefail

AWS_REGION="${AWS_REGION:-us-east-1}"
ROLE_NAME="${ROLE_NAME:-GitHubActionsTerraformRole}"
GITHUB_REPOSITORY="${GITHUB_REPOSITORY:-joewilliams92/aws-3tier-terraform-cicd}"

if ! command -v aws >/dev/null 2>&1; then
  echo "AWS CLI is required. Install it and configure an administrator profile, then rerun this script." >&2
  exit 1
fi

if ! aws sts get-caller-identity --region "$AWS_REGION" >/dev/null; then
  echo "AWS credentials are unavailable or invalid. Configure an administrator profile and rerun this script." >&2
  exit 1
fi

ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
PROVIDER_URL="https://token.actions.githubusercontent.com"
PROVIDER_ARN="arn:aws:iam::${ACCOUNT_ID}:oidc-provider/token.actions.githubusercontent.com"

if ! aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$PROVIDER_ARN" >/dev/null 2>&1; then
  aws iam create-open-id-connect-provider \
    --url "$PROVIDER_URL" \
    --client-id-list "sts.amazonaws.com" \
    --thumbprint-list "1b511abead59c6ce207077c0bf0e0043b1382612"
fi

TRUST_FILE="$(mktemp)"
trap 'rm -f "$TRUST_FILE"' EXIT
if command -v cygpath >/dev/null 2>&1; then
  TRUST_FILE_ARGUMENT="file://$(cygpath -w "$TRUST_FILE")"
else
  TRUST_FILE_ARGUMENT="file://$TRUST_FILE"
fi

cat >"$TRUST_FILE" <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Federated": "$PROVIDER_ARN"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "token.actions.githubusercontent.com:aud": "sts.amazonaws.com"
        },
        "StringLike": {
          "token.actions.githubusercontent.com:sub": [
            "repo:${GITHUB_REPOSITORY}:ref:refs/heads/main",
            "repo:${GITHUB_REPOSITORY}:pull_request"
          ]
        }
      }
    }
  ]
}
EOF

if aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
  aws iam update-assume-role-policy \
    --role-name "$ROLE_NAME" \
    --policy-document "$TRUST_FILE_ARGUMENT"
else
  aws iam create-role \
    --role-name "$ROLE_NAME" \
    --assume-role-policy-document "$TRUST_FILE_ARGUMENT" \
    --description "Role assumed by GitHub Actions for Terraform"
fi

aws iam attach-role-policy \
  --role-name "$ROLE_NAME" \
  --policy-arn "arn:aws:iam::aws:policy/AdministratorAccess"

ROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/${ROLE_NAME}"

if command -v gh >/dev/null 2>&1; then
  gh secret set AWS_ROLE_ARN --repo "$GITHUB_REPOSITORY" --body "$ROLE_ARN"
  echo "Configured AWS_ROLE_ARN secret: $ROLE_ARN"
else
  echo "Set the GitHub repository secret AWS_ROLE_ARN to: $ROLE_ARN"
fi
