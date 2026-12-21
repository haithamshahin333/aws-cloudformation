#!/usr/bin/env bash
# Check the templates and policies before you deploy. Makes no AWS changes.
#   1. cfn-lint on every template (offline).
#   2. With AWS credentials only: CloudFormation validate-template, and IAM Access Analyzer on every
#      policy document in templates/deployer.yaml and templates/iam.yaml.
#      Needs cloudformation:ValidateTemplate and access-analyzer:ValidatePolicy.
# Needs cfn-lint (pip install -r requirements.txt). Uses .venv/bin if it exists.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -d .venv/bin ]] && PATH="$PWD/.venv/bin:$PATH"

templates=(templates/*.yaml)

echo "== cfn-lint"
cfn-lint "${templates[@]}"

if ! aws sts get-caller-identity >/dev/null 2>&1; then
  echo "== AWS checks: no AWS credentials, skipped"
  exit 0
fi

echo "== CloudFormation validate-template"
# Catches what cfn-lint doesn't (e.g. intrinsics not allowed in Rules). Read-only. Also proves that each
# template fits the 51,200-byte limit for a template sent without S3.
for f in "${templates[@]}"; do
  aws cloudformation validate-template --template-body "file://$f" >/dev/null
done
echo "validated ${#templates[@]} templates"

echo "== IAM Access Analyzer"
policies=$(mktemp -d)
# Every policy, flattened to plain JSON (both branches of each !If).
for t in templates/deployer.yaml templates/iam.yaml; do
  python3 scripts/extract_policies.py "$t" "$policies"
done
failed=0
for f in "$policies"/*.json; do
  type=(--policy-type IDENTITY_POLICY)
  if [[ "$(basename "$f")" == *-trust.json ]]; then
    type=(--policy-type RESOURCE_POLICY --validate-policy-resource-type AWS::IAM::AssumeRolePolicyDocument)
  fi
  findings=$(aws accessanalyzer validate-policy "${type[@]}" \
    --policy-document "file://$f" --query 'findings[].[findingType,issueCode]' --output text)
  if grep -qE '^(ERROR|SECURITY_WARNING)' <<<"$findings"; then
    echo "FAIL $(basename "$f"):"; echo "$findings"; failed=1
  elif [[ -n "$findings" ]]; then
    echo "warn $(basename "$f"):"; echo "$findings"
  fi
done
echo "checked $(ls "$policies"/*.json | wc -l | tr -d " ") policy documents"
rm -rf "$policies"
exit $failed
