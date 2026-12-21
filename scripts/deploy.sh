#!/usr/bin/env bash
# Deploy the LangSmith stacks. One parameter file drives every stack.
#
#   scripts/deploy.sh <deployer|iam|base|cluster|all> <params-file>
#
#   deployer  <Prefix>-deployer  templates/deployer.yaml  deploy permissions (IAM team, once, as an administrator)
#   iam       <Prefix>-iam       templates/iam.yaml       the 9 LangSmith roles (IAM team)
#   base      <Prefix>-base      templates/base.yaml      security groups, VPC endpoints, RDS, Valkey, S3
#   cluster   <Prefix>-cluster   templates/cluster.yaml   EKS, node groups, sandboxes, ALB
#   all       iam, base and cluster, in that order
#
# Each stack gets the whole parameter file. The AWS CLI passes only the keys that the template declares.
# For the cluster stack, the script also passes the SSM path of each role ARN that the IAM stack writes
# (/langsmith/<Prefix>/iam/<key>-role-arn). No S3 bucket is needed: each template is under 51,200 bytes.
#
# Environment (all optional):
#   IAM_SERVICE_ROLE_ARN    CloudFormation service role for the IAM stack (deployer stack output IamServiceRoleArn)
#   INFRA_SERVICE_ROLE_ARN  service role for the base and cluster stacks (deployer stack output InfraServiceRoleArn)
#   STACK_TAGS              extra stack tags, "key=value key=value". CloudFormation copies them to the resources.
#   AWS_REGION, AWS_PROFILE as usual
# Every stack is tagged langsmith:prefix=<Prefix>.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() { echo "usage: $0 <deployer|iam|base|cluster|all> <params-file>" >&2; exit 2; }
[[ $# -eq 2 ]] || usage
what=$1 params_file=$2
[[ -f "$params_file" ]] || { echo "no such params file: $params_file" >&2; exit 2; }

# Value of a key in the parameter file, or empty.
param() { jq -r --arg k "$1" '.[] | select(.ParameterKey == $k) | .ParameterValue' "$params_file"; }

prefix=$(param Prefix)
[[ -n "$prefix" ]] || { echo "$params_file has no Prefix" >&2; exit 2; }

# The whole parameter file, as Key=Value.
params=()
while IFS= read -r line; do params+=("$line"); done \
  < <(jq -r '.[] | "\(.ParameterKey)=\(.ParameterValue)"' "$params_file")

# STACK_TAGS: extra space-separated key=value tags, e.g. ones a landing-zone policy requires on create.
read -r -a extra_tags <<< "${STACK_TAGS:-}"

# New stacks (and ones whose first create failed) deploy with rollback off: a rollback would keep the
# fixed-name buckets and snapshots and leave ROLLBACK_COMPLETE, so a retry could not proceed. With it
# off, fix the cause and run the same command again; CloudFormation resumes from the failed resource. A stack
# held in UPDATE_FAILED (a failed retry; only possible with rollback off) stays that way. Other updates keep rollback.
rollback_args() {
  local status
  status=$(aws cloudformation describe-stacks --stack-name "$1" \
    --query 'Stacks[0].StackStatus' --output text 2>/dev/null) || status=NONE
  case $status in NONE|CREATE_FAILED|UPDATE_FAILED) echo --disable-rollback ;; esac
}

# deploy_stack <name> <template> <service-role-arn or ""> [extra Key=Value ...]
deploy_stack() {
  local stack="$prefix-$1" template=$2 role=$3
  shift 3
  local args=(--template-file "$template" --stack-name "$stack" --no-fail-on-empty-changeset
              --tags "langsmith:prefix=$prefix" ${extra_tags[@]+"${extra_tags[@]}"}
              --parameter-overrides "${params[@]}" "$@")
  case $template in */deployer.yaml|*/iam.yaml) args+=(--capabilities CAPABILITY_NAMED_IAM) ;; esac
  [[ -n "$role" ]] && args+=(--role-arn "$role")

  echo "== $stack ($template)"
  aws cloudformation deploy "${args[@]}" $(rollback_args "$stack")
  aws cloudformation describe-stacks --stack-name "$stack" \
    --query 'Stacks[0].Outputs[].[OutputKey,OutputValue]' --output table
}

# The IAM stack's SSM handoff: the SSM path of each role (unless the file sets it).
# CloudFormation reads the role ARN from SSM on every deployment.
role_paths() {
  local pair name
  for pair in ClusterRoleArn:cluster NodeRoleArn:node SandboxNodeRoleArn:sandbox-node \
              AppPodRoleArn:app-pod SmithdbPodRoleArn:smithdb-pod SandboxHostPodRoleArn:sandbox-host-pod \
              AlbControllerRoleArn:alb-controller EbsCsiRoleArn:ebs-csi \
              ClusterAutoscalerRoleArn:cluster-autoscaler; do
    name=${pair%%:*}
    [[ -z "$(param "$name")" ]] && echo "$name=/langsmith/$prefix/iam/${pair#*:}-role-arn"
  done
  return 0
}

deploy_cluster() {
  local paths=()
  while IFS= read -r line; do paths+=("$line"); done < <(role_paths)
  deploy_stack cluster templates/cluster.yaml "${INFRA_SERVICE_ROLE_ARN:-}" ${paths[@]+"${paths[@]}"}
}

case $what in
  deployer) deploy_stack deployer templates/deployer.yaml "" ;;
  iam) deploy_stack iam templates/iam.yaml "${IAM_SERVICE_ROLE_ARN:-}" ;;
  base) deploy_stack base templates/base.yaml "${INFRA_SERVICE_ROLE_ARN:-}" ;;
  cluster) deploy_cluster ;;
  all)
    deploy_stack iam templates/iam.yaml "${IAM_SERVICE_ROLE_ARN:-}"
    deploy_stack base templates/base.yaml "${INFRA_SERVICE_ROLE_ARN:-}"
    deploy_cluster ;;
  *) usage ;;
esac
