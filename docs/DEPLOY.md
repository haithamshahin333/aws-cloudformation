# Deploy LangSmith on AWS

This is the full procedure, from an empty account to a running LangSmith. Read the [README](../README.md) first.
It tells you what each stack creates.

Each step has the same layout:

- **Who:** the team, and the computer that it uses.
- **You need:** the items that must be ready before you start the step.
- **Do:** the commands.
- **Check:** how you know that the step worked.

Run all commands from the root folder of this repository. Replace each value in angle brackets, for example
`<Prefix>`, with your own value. [REFERENCE.md](REFERENCE.md) explains each parameter, output, role and permission.

## Contents

1. [Prerequisites](#prerequisites) and the [worksheet](#worksheet)
2. CloudFormation, from the deployer's computer:
   [1 Check](#step-1-check-the-templates) ·
   [2 Parameter file](#step-2-write-the-parameter-file) ·
   [3 Deployer stack](#step-3-deploy-the-deployer-stack) ·
   [4 IAM stack](#step-4-deploy-the-iam-stack) ·
   [5 Base stack](#step-5-deploy-the-base-stack) ·
   [6 Cluster stack](#step-6-deploy-the-cluster-stack)
3. Kubernetes, from the admin machine:
   [7 Connect](#step-7-connect-to-the-cluster) ·
   [8 Secrets](#step-8-create-the-secrets-and-the-database-users) ·
   [9 Values](#step-9-write-the-helm-values) ·
   [10 Add-ons](#step-10-install-the-cluster-add-ons) ·
   [11 LangSmith](#step-11-install-langsmith) ·
   [12 Check](#step-12-check-the-installation)
4. [If a stack fails](#if-a-stack-fails) · [Change a deployment](#change-a-deployment) ·
   [Delete the deployment](#delete-the-deployment)

## Prerequisites

Get every item before you start step 1. Other teams supply some items, so this part can take days.

### Tools

The deployment uses two computers. One computer can do both jobs, if it is inside your network.

- The **deployer's computer** (or pipeline) runs steps 1 to 6. It needs the public AWS APIs only.
- The **admin machine** runs steps 7 to 12. It is a computer or CI runner inside your network, because the EKS API
  is private.

| Tool | Where | Check |
|---|---|---|
| AWS CLI version 2 | Both | `aws --version` shows `aws-cli/2.` |
| `bash` and `jq` | Both | `jq --version` |
| Python 3 and `uv` | Deployer's computer (step 1) | `uv --version` |
| `kubectl`, `helm` 3, `envsubst` (GNU gettext) and OpenSSL 3 | Admin machine | `kubectl version --client`, `helm version`, `envsubst --version`, `openssl version` |

Check your AWS credentials:

```bash
aws sts get-caller-identity
```

**Expected result:** your account ID and the ARN of your role.

### AWS account

- [ ] **One account and one commercial region.** All four stacks go in the same account and region.
- [ ] **Required tags.** If a service control policy (SCP) refuses resources without specified tags, get the tag
      keys and values. You give them in `STACK_TAGS` (step 2).

### Network

The network team supplies the network. [REFERENCE.md, Network](REFERENCE.md#network) explains each item: the
traffic flows, the subnet sizes, the VPC endpoints and the security groups.

- [ ] A **VPC** with DNS resolution and DNS hostnames on.
- [ ] **Node subnets**: private, one in each of 2 or 3 Availability Zones (AZs). Large enough for every pod: a /22
      in each AZ for prod, a /24 for dev.
- [ ] **Data subnets**: private, in 2 or 3 AZs. They can be the node subnets.
- [ ] **ALB subnets** (only with the stack's ALB, `CreateLoadBalancer=true`): private, in 2 or 3 AZs. They can be
      the node subnets.
- [ ] **Users to the ALB** on port 443 (and 80, which redirects to 443), only with the stack's ALB. You need routes
      and firewall rules from the user networks to the ALB subnets, and the users' CIDR or a managed prefix list.
- [ ] **Admin machine to the EKS API** on port 443: its CIDR or a managed prefix list.
- [ ] **Admin machine to the AWS APIs** on port 443, for steps 7 to 12: STS, EKS, CloudFormation, Secrets Manager
      and Elastic Load Balancing. The path can go through the VPC endpoints or through your normal outbound path.
- [ ] **Nodes to `beacon.langchain.com`** on port 443, for the LangSmith license check.
- [ ] **Nodes to your internal container registry.** ECR in the same account needs only the ECR VPC endpoints and the S3
      gateway endpoint.
- [ ] **Admin machine to the Helm chart repositories** on port 443, or a copy of the charts.
- [ ] **Nodes to the AWS APIs**: the base stack creates the VPC endpoints (`CreateVpcEndpoints=true`), or your
      network team supplies them. The list must include `eks-auth`.
- [ ] **DNS** for the LangSmith hostname: a Route 53 private hosted zone, or your own DNS. Corporate DNS must
      forward the name to the VPC.
- [ ] **Firewalls and network ACLs** allow these flows and their return traffic. Network ACLs do not track
      connections, so they must also allow the return ports (TCP 1024 to 65535).
- [ ] **Security groups**: the stacks create them (the default), or your network team supplies some or all of them.
      A supplied group must allow the traffic in the table below. See
      [REFERENCE.md, Security groups](REFERENCE.md#security-groups).

**Traffic inside the VPC.** LangSmith needs these flows between its own parts. The stacks' security groups allow
exactly these. If your network team supplies the groups, or filters traffic between the subnets, it must allow them.

| # | From | To | Port | Why |
|---|---|---|---|---|
| A | EKS control plane, nodes and pods | EKS control plane, nodes and pods | All traffic, both directions | Kubernetes: the API, kubelet (10250), webhooks, CoreDNS (53), pod to pod |
| B | ALB | Nodes (pods) | TCP 10080 (Envoy Gateway on) or TCP 8080 (off) | The ALB sends user requests into the cluster |
| C | Nodes (pods) | RDS PostgreSQL, both instances | TCP 5432 | LangSmith and SmithDB databases |
| D | Nodes (pods) | Core Valkey cache | TCP 6379 | LangSmith cache and queues |
| E | Nodes (pods) | JuiceFS Valkey cache | TCP 6379 | Sandbox file system metadata (sandboxes on) |
| F | Nodes (pods) | Interface VPC endpoints | TCP 443 | AWS APIs: ECR, STS, EKS, Pod Identity and others. (S3 uses a gateway endpoint, which needs a route, not a security group rule.) |

Pods use IP addresses from the node subnets, so a rule for the node subnets also covers the pods. Flows from
outside these parts (users to the ALB, the admin machine to the EKS API and the endpoints, and outbound traffic to
`beacon.langchain.com` and your registry) are in the checklist above.

Check the network. These commands make no changes.

1. DNS on the VPC:

   ```bash
   aws ec2 describe-vpc-attribute --vpc-id <VpcId> --attribute enableDnsSupport
   aws ec2 describe-vpc-attribute --vpc-id <VpcId> --attribute enableDnsHostnames
   ```

   **Expected result:** `"Value": true` for both.

2. The AZ and the free addresses of each subnet:

   ```bash
   aws ec2 describe-subnets --subnet-ids <subnet-1> <subnet-2> <subnet-3> \
     --query 'Subnets[].[SubnetId,AvailabilityZone,CidrBlock,AvailableIpAddressCount,MapPublicIpOnLaunch]' \
     --output table
   ```

   **Expected result:** each subnet of a set is in a different AZ. `MapPublicIpOnLaunch` is `False`.

3. The routes of the node subnets:

   ```bash
   aws ec2 describe-route-tables --filters Name=association.subnet-id,Values=<node-subnet-id> \
     --query 'RouteTables[].[RouteTableId,Routes[].[DestinationCidrBlock,GatewayId,NatGatewayId,TransitGatewayId]]'
   ```

   **Expected result:** a route table ID (for `RouteTableIds`). No route goes to an internet gateway (`igw-...`).
   The default route (`0.0.0.0/0`) goes to your outbound path, for example a NAT gateway or a Transit Gateway.

   If the output is empty, the subnet uses the main route table of the VPC. Use this filter instead:
   `--filters Name=vpc-id,Values=<VpcId> Name=association.main,Values=true`.

4. The VPC endpoints that exist (only if your network team supplies them):

   ```bash
   aws ec2 describe-vpc-endpoints --filters Name=vpc-id,Values=<VpcId> \
     --query 'VpcEndpoints[].[ServiceName,VpcEndpointType,PrivateDnsEnabled]' --output table
   ```

   **Expected result:** every service in [the endpoint table](REFERENCE.md#aws-service-endpoints), including
   `eks-auth`. If the endpoints are in a central VPC, ask your network team for the list.

5. The private hosted zone (optional):

   ```bash
   aws route53 get-hosted-zone --id <PrivateHostedZoneId> --query 'HostedZone.[Name,Config.PrivateZone]'
   ```

   **Expected result:** the zone name and `true`.

You check the outbound path from the nodes in step 7, when the cluster exists.

### IAM

The IAM or security team supplies these items.

- [ ] **A cluster admin role.** An existing role that the platform team uses with `kubectl` and `helm`. Check:

  ```bash
  aws iam get-role --role-name <name> --query Role.Arn --output text
  ```

- [ ] **The deploy option**: CloudFormation service roles (recommended), direct, or a deployer with administrator
      rights that skips step 3. See [step 3](#step-3-deploy-the-deployer-stack).
- [ ] Optional: a **role path** and a **permissions boundary**, if your organization requires them on new roles.
- [ ] Optional: your own **KMS keys**. Without them, every resource is still encrypted, with keys that AWS manages.
      **Decide before the first deployment.** You cannot change the key of RDS, ElastiCache or EKS secrets later.
      Read [REFERENCE.md, KMS keys](REFERENCE.md#kms-keys) first.

### Hostname, certificate and license

- [ ] A **hostname** for LangSmith, for example `langsmith.corp.example.com`.
- [ ] An **ACM certificate** for that hostname, in the same region. Not needed without the stack's ALB (`CreateLoadBalancer=false`). Check:

  ```bash
  aws acm describe-certificate --certificate-arn <CertificateArn> \
    --query 'Certificate.[Status,DomainName,SubjectAlternativeNames]'
  ```

  **Expected result:** `ISSUED`, and your hostname in the domain name or in the alternative names.

- [ ] A **LangSmith license key** from LangChain. You type it in step 8. Do not put it in the parameter file or in
      a values file.

### Container images

The nodes pull every LangSmith and add-on image from **your internal container registry**, not from Docker Hub
or other public registries. Copy the images there before you start step 7. This repository has no copy script.
Use the tools of your registry, or the LangChain guide
[Mirror the LangSmith images](https://docs.langchain.com/langsmith/self-host-mirroring-images).

- [ ] **A registry path**, for example `registry.corp.example.com/langsmith` or
      `111122223333.dkr.ecr.us-east-1.amazonaws.com/langsmith`. These steps call it `<ImageRegistry>`.
- [ ] **Every image below is in the registry**, at `<ImageRegistry>/` followed by the full original path. For
      example, `docker.io/langchain/langsmith-backend:0.18.2026120701` goes to
      `<ImageRegistry>/docker.io/langchain/langsmith-backend:0.18.2026120701`. The LangSmith chart builds the
      image names this way, so keep the `docker.io/...` part.
- [ ] **The nodes can pull from the registry.** ECR in the same account works with no other setup: the node roles
      can pull from it, through the ECR VPC endpoints and the S3 gateway endpoint (ECR stores image layers in S3). For
      another registry, the nodes need a network path to it.
      If it needs credentials, you also need a pull Secret (see `imagePullSecrets` in `helm/values.yaml`).

| Image | Used by |
|---|---|
| `docker.io/langchain/langsmith-backend:0.18.2026120701` | LangSmith |
| `docker.io/langchain/langsmith-frontend:0.18.2026120701` | LangSmith |
| `docker.io/langchain/langsmith-ace-backend:0.18.2026120701` | LangSmith |
| `docker.io/langchain/smithdb:0.18.2026120701` | LangSmith (SmithDB) |
| `docker.io/langchain/sandbox-host:0.18.2026120701` | LangSmith (sandboxes) |
| `public.ecr.aws/eks/aws-load-balancer-controller:v3.7.1` | AWS Load Balancer Controller |
| `registry.k8s.io/autoscaling/cluster-autoscaler:v1.36.2` | Cluster Autoscaler |
| `docker.io/envoyproxy/gateway:v1.10.1` | Envoy Gateway |
| `docker.io/envoyproxy/envoy:distroless-v1.40.2` | Envoy Gateway (the proxy) |
| `docker.io/postgres:18-alpine` | The Job that creates the database users ([step 8](#step-8-create-the-secrets-and-the-database-users)) |

The images are for `linux/amd64`. The EKS add-ons that the cluster stack installs (VPC CNI, CoreDNS and the
others) are not in the list. EKS pulls them from AWS through the ECR VPC endpoints.

A sandbox from the default image needs no other image. A sandbox from your own image, for example
`python:3.12-slim`, pulls that image when you create it. Register your registry in LangSmith, and use the full name
of the image in your registry.

If you change a chart version, the list changes. The LangSmith images are in the chart's `values.yaml`, under
`images`.

Check one image, for example with ECR:

```bash
aws ecr describe-images --repository-name langsmith/docker.io/langchain/langsmith-backend \
  --image-ids imageTag=0.18.2026120701 --query 'imageDetails[].imageTags'
```

### A Prefix

- [ ] A **`Prefix`**, for example `lsprod`. Use 2 to 15 characters: lowercase letters, digits and single hyphens.
      Start with a letter. You cannot change it after the deployment. For each test deployment, use a new
      `Prefix`, because some resources stay after you delete a stack.

## Worksheet

Copy this table and fill it in. You use the values in steps 2 to 9.

| Value | Your value | Example |
|---|---|---|
| Account ID | | `111122223333` |
| Region | | `us-east-1` |
| `Prefix` | | `lsprod` |
| VPC ID | | `vpc-0123456789abcdef0` |
| Node subnet IDs (one for each AZ) | | `subnet-0aaa...,subnet-0bbb...` |
| Data subnet IDs | | the node subnets |
| ALB subnet IDs | | the node subnets |
| Users' CIDR or prefix list | | `10.0.0.0/8` |
| Admin machine's CIDR or prefix list | | `10.20.0.0/24` |
| Cluster admin role ARN | | `arn:aws:iam::111122223333:role/PlatformAdmin` |
| Hostname | | `langsmith.corp.example.com` |
| Email of the first LangSmith admin | | `admin@corp.example.com` |
| Certificate ARN | | `arn:aws:acm:us-east-1:111122223333:certificate/...` |
| Private hosted zone ID (optional) | | `Z0123456789ABCDEFGHIJ` |
| Internal image registry path | | `registry.corp.example.com/langsmith` |
| VPC endpoints: stack or network team | | stack |
| Security groups: stack, or the IDs from your network team | | stack |
| Route table IDs (if the stack creates the endpoints) | | `rtb-0123...` |
| Sandboxes on or off ([how](REFERENCE.md#turn-sandboxes-on-or-off)) | | on |
| Your own KMS keys (optional) | | blank (AWS managed keys) |
| Role path and permissions boundary (optional) | | `/` and blank |
| Deploy option | | service roles |
| Roles that deploy the stacks (optional) | | `PlatformPipeline` |
| Required tags | | `owner=platform environment=prod` |

## Step 1: Check the templates

**Who:** anyone, on the deployer's computer.

**You need:** Python 3 and `uv`. AWS credentials are optional.

**Do:**

```bash
export AWS_REGION=<Region>     # only if you have AWS credentials
uv venv && uv pip install -r requirements.txt
scripts/validate.sh
```

**Check:** the script ends without an error and shows no `FAIL` lines. It runs `cfn-lint` on every template. With
AWS credentials, it also runs `aws cloudformation validate-template` on every template, and IAM Access Analyzer on
every policy in `templates/deployer.yaml` and `templates/iam.yaml`. The IAM team can use that output in its review.
These two checks need the permissions `cloudformation:ValidateTemplate` and `access-analyzer:ValidatePolicy`.
Without them, the script stops with `AccessDenied`. Then run it with other credentials, or without credentials.

## Step 2: Write the parameter file

**Who:** the platform team, on the deployer's computer.

**You need:** the [worksheet](#worksheet).

One JSON file holds the values for all four stacks. `scripts/deploy.sh` gives the whole file to each stack, and the
AWS CLI passes each stack only the parameters that its template has. Thus the stacks always agree.

**Do:**

1. Copy an example file. `params/dev.json` has only the required values, so it uses the small default sizes.
   `params/prod.json` adds production sizes and the optional DNS value.

   ```bash
   cp params/prod.json params/<Prefix>.json
   ```

   `.gitignore` keeps `params/<Prefix>.json` out of Git, because it holds your account, VPC and subnet IDs. Do not
   use `dev` or `prod` as the `Prefix`: the copy would replace an example file, and Git would track it.

2. Replace every example value with a value from your worksheet. The required parameters:

   | Parameter | Value |
   |---|---|
   | `Prefix` | Your `Prefix` |
   | `VpcId`, `NodeSubnetIds`, `DataSubnetIds` | Your VPC and subnets. Separate subnet IDs with commas. |
   | `AlbSubnetIds`, `CertificateArn` | The ALB subnets and the certificate. Leave them out with `CreateLoadBalancer=false`. |
   | `AllowedClientCidr` or `AllowedClientPrefixListId` | The users. If both are blank, no user can connect. Not used when you supply the ALB security group, or with `CreateLoadBalancer=false`. |
   | `AdminCidr` or `AdminPrefixListId` | The admin machine. If both are blank, no admin can reach the EKS API. Not used for a security group that you supply. |
   | `AdminRoleArn` | The cluster admin role |
   | `Hostname` | The LangSmith hostname. The stack uses it only for the DNS record, but you need it in step 9. |

3. Add the optional values that you need. For example, to let the base stack create the VPC endpoints:

   ```json
   { "ParameterKey": "CreateVpcEndpoints", "ParameterValue": "true" },
   { "ParameterKey": "RouteTableIds", "ParameterValue": "rtb-0123456789abcdef0,rtb-0fedcba9876543210" }
   ```

   [REFERENCE.md, Parameters](REFERENCE.md#parameters) lists every parameter, its stack and its default. Do not
   put passwords, tokens or license keys in the file.

4. Set the region, and the tags that your organization requires. Every later step in this shell uses them.

   ```bash
   export AWS_REGION=<Region>
   export STACK_TAGS="owner=platform environment=prod"   # optional
   ```

   CloudFormation copies the stack tags to the resources. `deploy.sh` also adds the tag
   `langsmith:prefix=<Prefix>` to every stack.

**Check:** the file is valid JSON and contains no example values:

```bash
jq -r '.[] | "\(.ParameterKey) = \(.ParameterValue)"' params/<Prefix>.json
grep -nE '0123456789|fedcba98|-0(aaa|bbb|ccc|ddd|eee|fff)|111122223333|example\.com' params/<Prefix>.json
```

**Expected result:** the first command lists your values. The second command shows no lines.

## Step 3: Deploy the deployer stack

**Who:** the IAM team, once, with administrator rights in IAM.

**You need:** the parameter file from step 2, the deploy option, and `AWS_REGION` and `STACK_TAGS` set as in step 2
item 4.

**What this step gives you.** Steps 4 to 6 create IAM roles, an EKS cluster, databases and other resources, so
they need strong permissions. This step decides who holds those permissions. The deployer stack
(`templates/deployer.yaml`) creates IAM roles and policies only. It creates no network, data or compute
resources, and it costs nothing.

The deployer stack does two things:

- It writes the exact permissions that steps 4 to 6 need, as customer managed policies. Each policy is limited to
  the resources of one `Prefix`. For example, the IAM stack policy can change only roles named `<Prefix>-*`.
- With service roles, it also creates two roles that only CloudFormation can use: `cfn-<Prefix>-iam` for step 4,
  and `cfn-<Prefix>-infra` for steps 5 and 6.

Select one option:

| | A. Service roles (recommended) | B. Direct | C. Skip this step |
|---|---|---|---|
| Use it when | The deployers must not hold broad permissions | You want limited policies, without service roles | The deployer of steps 4 to 6 already has administrator rights |
| Setting | `UseServiceRoles=true` (default) | `UseServiceRoles=false` | Do not deploy the deployer stack |
| Who creates the resources of steps 4 to 6 | CloudFormation, with the service roles | The deployers, with the policies of this stack | The deployer, with its administrator rights |
| What a deployer can do | Only start, monitor and delete its own stacks | Everything that its stacks do, also outside CloudFormation | Everything in the account |
| Policies for the IAM stack deployer | `<Prefix>-call-iam-stack` | `<Prefix>-deploy-iam-stack` | None |
| Policies for the base and cluster deployer | `<Prefix>-call-infra-stacks` | `<Prefix>-deploy-infra-core`, `-network` and `-data` | None |
| Who can update or delete the stacks later | A principal with the `call` policy. CloudFormation keeps the service role of each stack. | A principal with the `deploy` policies | An administrator |
| `IAM_SERVICE_ROLE_ARN` and `INFRA_SERVICE_ROLE_ARN` in steps 4 to 6 | Set them | Leave them unset | Leave them unset |

With options A and B, the IAM team and the platform team can work separately. The platform team deploys the base
and cluster stacks, but it cannot create or change IAM roles. With option A, CloudTrail also shows the service
role as the principal that made each change.

With option C, go to [step 4](#step-4-deploy-the-iam-stack). CloudFormation then creates every resource with the
deployer's own credentials. An administrator also creates the service-linked roles automatically.

[REFERENCE.md, Deployer permissions](REFERENCE.md#deployer-permissions) explains each policy.

**Do** (options A and B):

1. Add the deployer settings to the parameter file. All are optional:

   | Parameter | Value |
   |---|---|
   | `UseServiceRoles` | `true` (default) or `false` |
   | `IamDeployerRoleName` | The name of an existing role that deploys the IAM stack, for example a pipeline role. The stack attaches its policy. Blank: you attach it yourself. |
   | `InfraDeployerRoleName` | The same, for the role that deploys the base and cluster stacks |
   | `RolePath` | The IAM path of the new roles. Default `/`. |

2. Deploy the stack:

   ```bash
   scripts/deploy.sh deployer params/<Prefix>.json
   ```

3. If you did not give the role names, attach the policies yourself. The outputs `IamDeployerPolicies` and
   `InfraDeployerPolicies` give their ARNs. With `UseServiceRoles=false`, `InfraDeployerPolicies` is a list of 3
   ARNs, separated by commas. Attach each one.
   - A pipeline role: `aws iam attach-role-policy --role-name <role> --policy-arn <policy-arn>`, once for each ARN.
   - A person in IAM Identity Center: add the policies to the permission set as customer managed policies.

4. In a fresh account, AWS creates a service-linked role the first time that the account uses EKS, RDS and some
   other services. The infra policy lets CloudFormation create them (with service roles, through `cfn-<Prefix>-infra`).
   To create them now instead:

   ```bash
   for s in eks.amazonaws.com eks-nodegroup.amazonaws.com rds.amazonaws.com elasticache.amazonaws.com \
            elasticloadbalancing.amazonaws.com autoscaling.amazonaws.com; do
     aws iam create-service-linked-role --aws-service-name "$s" 2>/dev/null || echo "exists: $s"
   done
   ```

   `exists` can also mean that you do not have permission. If you are not sure, run the command for that service
   without `2>/dev/null`, and read the error.

**Check:** the script ends with the outputs table. With service roles, give the values of `IamServiceRoleArn`
and `InfraServiceRoleArn` to the teams that do steps 4 to 6.

## Step 4: Deploy the IAM stack

**Who:** the IAM team, as the IAM stack deployer.

**You need:** the deployer stack (step 3, options A and B), the parameter file, `AWS_REGION` and `STACK_TAGS` (step 2 item 4), and
`IamServiceRoleArn` (service roles only).

If your company requires a permissions boundary on new roles, set `PermissionsBoundaryArn` in the parameter file.
The IAM stack attaches it to the 9 LangSmith roles.

**Do:**

```bash
export IAM_SERVICE_ROLE_ARN=<IamServiceRoleArn>   # service roles only
scripts/deploy.sh iam params/<Prefix>.json
```

This takes a few minutes.

**Check:**

```bash
aws cloudformation describe-stack-resources --stack-name <Prefix>-iam \
  --query "StackResources[?ResourceType=='AWS::SSM::Parameter'].PhysicalResourceId" --output text
```

**Expected result:** 9 SSM parameters, for example `/langsmith/<Prefix>/iam/cluster-role-arn`. The cluster stack
reads the role ARNs from them.

If your IAM team creates the roles another way, it must write the same 9 SSM parameters. See
[REFERENCE.md, IAM roles](REFERENCE.md#iam-roles).

## Step 5: Deploy the base stack

**Who:** the platform team, as the infra deployer.

**You need:**

- Every [network prerequisite](#network).
- The parameter file, and `InfraServiceRoleArn` (service roles only).
- `STACK_TAGS` and `AWS_REGION` from step 2.

**Do:**

```bash
export INFRA_SERVICE_ROLE_ARN=<InfraServiceRoleArn>   # service roles only
scripts/deploy.sh base params/<Prefix>.json
```

This takes approximately 15 to 25 minutes, because RDS and ElastiCache are slow to create. CloudFormation checks
the parameter rules first. For example, `CreateVpcEndpoints=true` needs `RouteTableIds`. If a rule fails, nothing
is created. If your terminal closes, CloudFormation continues.

**Check:** the script ends with the outputs table. It has `InternalSecurityGroupId`, which the cluster stack reads
(a CloudFormation export). It also has the database, cache and bucket outputs for
steps 8 and 9.

## Step 6: Deploy the cluster stack

**Who:** the platform team, as the infra deployer.

**You need:** the IAM stack (step 4) and the base stack (step 5), both complete. The same shell as step 5.

**Do:**

```bash
scripts/deploy.sh cluster params/<Prefix>.json
```

This takes approximately 20 to 30 minutes. EKS creates the cluster first, then the node groups and the add-ons.
`deploy.sh` gives the stack the SSM path of each role, so CloudFormation reads the role ARNs from the IAM stack.

To watch the progress, run this command in a second terminal:

```bash
aws cloudformation describe-stack-events --stack-name <Prefix>-cluster --max-items 10 \
  --query 'StackEvents[].[Timestamp,LogicalResourceId,ResourceStatus]' --output table
```

A status that ends in `_IN_PROGRESS` is normal. A status with `FAILED` needs action: see
[If a stack fails](#if-a-stack-fails).

**Check:** the script ends with the outputs table: `ClusterName`, `AlbDnsName`, `TargetGroupArn` and the sandbox
values. Steps 7 to 12 read the outputs of both stacks with the command `out`, so you do not copy them.

One output needs action now. If you did not give `PrivateHostedZoneId`, create a DNS record from `Hostname` to
`AlbDnsName` in your own DNS.

**One command for steps 4 to 6.** If one principal can deploy all three stacks, `scripts/deploy.sh all
params/<Prefix>.json` runs them in sequence. With service roles, set both `IAM_SERVICE_ROLE_ARN` and
`INFRA_SERVICE_ROLE_ARN` first.

## Steps 7 to 12: install LangSmith

**Who:** the platform team, on the **admin machine**, with the cluster admin role (`AdminRoleArn`).

You install every chart directly from its upstream repository. This repository supplies only one file for the
Helm side: `helm/values.yaml`, the LangSmith values for this infrastructure. With `params/prod.json`, also
`helm/values-prod.yaml`, the production values (step 11).

**The admin machine needs:**

- The tools in [Prerequisites](#tools): AWS CLI, `jq`, `kubectl`, `helm`, `envsubst` and OpenSSL 3.
- A network path to the EKS API, to the AWS APIs, and to the chart repositories in the table below
  ([REFERENCE.md, Traffic flows](REFERENCE.md#traffic-flows)).
- These AWS permissions:

  | Permission | Used in |
  |---|---|
  | `sts:AssumeRole` on `AdminRoleArn` (only if you use `--role-arn` in step 7) | Step 7 |
  | `eks:DescribeCluster`, `eks:ListAddons` on the cluster | Steps 7 and 10 |
  | `cloudformation:DescribeStacks` on `<Prefix>-base` and `<Prefix>-cluster` | All steps: they read the stack outputs |
  | `secretsmanager:GetSecretValue` on `PostgresMasterSecretArn`, `MetastoreMasterSecretArn` and `JfsRedisSecretArn`. With your own data key, also `kms:Decrypt` on it. | Step 8 |
  | `elasticloadbalancing:DescribeTargetHealth` | Step 11 |

**Chart versions.** Use these versions together. The image tags are the chart defaults. The commands
change only the registry.

| Chart | Repository | Version |
|---|---|---|
| `langsmith` | `https://langchain-ai.github.io/helm` | 0.18.20 |
| `aws-load-balancer-controller` | `https://aws.github.io/eks-charts` | 3.7.1 |
| `cluster-autoscaler` | `https://kubernetes.github.io/autoscaler` | 9.59.0 |
| `gateway-helm` (Envoy Gateway) | `oci://docker.io/envoyproxy/gateway-helm` | 1.10.1 |

The Cluster Autoscaler minor version must match the Kubernetes minor version (1.36). No chart release runs
Cluster Autoscaler 1.36, so step 10 installs chart 9.59.0 and sets the image tag to `v1.36.2`.

If the admin machine cannot reach the chart repositories, run `helm pull` with the same repository and version on
a computer with internet access. Copy the `.tgz` files to the admin machine. Then, in steps 10 and 11, give the
`.tgz` file instead of the chart name.

**Container images.** Every image comes from your internal registry. The images must be there before you start
(see [Container images](#container-images)). Each command below that names an image uses the variable
`REGISTRY` from step 7.

**Pod Identity, not IRSA.** The LangSmith guides show `eks.amazonaws.com/role-arn` annotations on the service
accounts. Do not add them. The service accounts get their AWS roles from the Pod Identity associations that the
cluster stack created. Those associations expect the namespace `langsmith` and the release name `langsmith`.

## Step 7: Connect to the cluster

**You need:** the cluster stack (step 6), the cluster admin role, and your registry path.

**Do:**

1. Set the variables for this shell. Steps 8 to 12 use them. If you open a new shell, do this again.

   ```bash
   export PREFIX=<Prefix> AWS_REGION=<Region> REGISTRY=<ImageRegistry>
   out() {
     for s in base cluster; do
       aws cloudformation describe-stacks --stack-name "$PREFIX-$s" \
         --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue | [0]" --output text
     done | grep -vx None
   }
   ```

   `out` prints one output of the base or cluster stack. For example, `out ClusterName` prints your `Prefix`.
   `REGISTRY` is your internal registry path, without a trailing `/`.

2. Add the cluster to your `kubectl` configuration:

   ```bash
   aws eks update-kubeconfig --name "$PREFIX" --region "$AWS_REGION" --role-arn <AdminRoleArn>
   ```

   If your credentials already are the cluster admin role, leave out `--role-arn`.

3. Check the nodes and the add-ons:

   ```bash
   kubectl get nodes -L eks.amazonaws.com/nodegroup
   aws eks list-addons --cluster-name "$PREFIX"
   kubectl get pods -n kube-system
   ```

   **Expected result:** each node shows `Ready`. With the dev sizes and sandboxes on, there are 6 nodes: 4
   general, 1 SmithDB and 1 sandbox. There are 6 add-ons: `vpc-cni`, `coredns`, `kube-proxy`,
   `eks-pod-identity-agent`, `aws-ebs-csi-driver` and `metrics-server`. All pods in `kube-system` show `Running`.

   If `kubectl` cannot connect, check the path from the admin machine to the EKS API on port 443, and
   `AdminCidr` or `AdminPrefixListId`. An admin machine outside the VPC also needs DNS forwarding (see
   [REFERENCE.md, DNS](REFERENCE.md#dns)).

4. Check the outbound path from the nodes. LangSmith does not start without the path to `beacon.langchain.com`.

   ```bash
   kubectl run nettest --rm -i --restart=Never --image=$REGISTRY/docker.io/postgres:18-alpine \
     -- wget -q -O /dev/null -T 10 https://beacon.langchain.com/
   ```

   **Expected result:** no output, or `server returned error`. Both show that the path works. `download timed out`
   or `bad address` shows that the path or the DNS is missing. If the pod stays in `ImagePullBackOff`, the nodes
   cannot pull from your registry.

## Step 8: Create the secrets and the database users

**You need:** step 7, the variables from step 7 in this shell, and your LangSmith license key.

LangSmith reads its passwords and connection details from Kubernetes Secrets. `helm/values.yaml` refers to each
Secret by name. In this step you create them.

The commands in this step do not show a secret value on the screen, and do not put it in the shell history or
in a command line. Temporary files go in a private folder, which you delete at the end of the step.

**Do:**

1. Create the namespace. The sandbox host needs privileged pods, so the namespace allows them.

   ```bash
   kubectl create namespace langsmith
   kubectl label namespace langsmith pod-security.kubernetes.io/enforce=privileged
   ```

2. Create the StorageClass for the SmithDB cache disk. `helm/values.yaml` uses it. `helm/values-prod.yaml` puts the
   cache on the local NVMe of the SmithDB nodes instead, so production does not use it:

   ```bash
   kubectl apply -f - <<'EOF'
   apiVersion: storage.k8s.io/v1
   kind: StorageClass
   metadata:
     name: gp3-encrypted
   provisioner: ebs.csi.aws.com
   volumeBindingMode: WaitForFirstConsumer
   reclaimPolicy: Delete
   allowVolumeExpansion: true
   parameters:
     type: gp3
     encrypted: "true"
     iops: "7000"        # SmithDB needs at least 7000 IOPS and 1000 MiB/s for its cache
     throughput: "1000"
   EOF
   ```

   If you set `EbsKmsKeyArn`, add the line `kmsKeyId: <EbsKmsKeyArn>` under `parameters`. If a service control
   policy requires tags on new EBS volumes, add one line for each tag, for example
   `tagSpecification_1: "owner=platform"`. `STACK_TAGS` does not reach these volumes.

3. Make a private folder for the temporary files:

   ```bash
   umask 077; d=$(mktemp -d)
   ```

4. Create the Secret `langsmith-config`. Paste your license key when the first command waits for input, then push
   Enter. The key does not show on the screen.

   ```bash
   read -rs LS_LICENSE && printf %s "$LS_LICENSE" > "$d/langsmith_license_key"; unset LS_LICENSE
   openssl rand -hex 32 | tr -d '\n' > "$d/api_key_salt"
   openssl rand -hex 32 | tr -d '\n' > "$d/jwt_secret"
   # The first admin password. LangSmith needs a lowercase letter, an uppercase letter and a symbol.
   printf '%s-Aa' "$(openssl rand -base64 24 | tr -d '\n+/=')" > "$d/initial_org_admin_password"
   # The key that signs sandbox callbacks: an Ed25519 private key in JWK format.
   openssl genpkey -algorithm ED25519 -out "$d/cb.pem"
   jwk_x=$(openssl pkey -in "$d/cb.pem" -pubout -outform DER | tail -c 32 | base64 | tr '+/' '-_' | tr -d '=\n')
   jwk_d=$(openssl pkey -in "$d/cb.pem" -outform DER | tail -c 32 | base64 | tr '+/' '-_' | tr -d '=\n')
   printf '{"kty":"OKP","crv":"Ed25519","alg":"EdDSA","use":"sig","kid":"sandbox-callback-%s","x":"%s","d":"%s"}' \
     "$(openssl rand -hex 8)" "$jwk_x" "$jwk_d" > "$d/sandbox_callback_signing_jwk"
   unset jwk_x jwk_d; rm "$d/cb.pem"
   kubectl -n langsmith create secret generic langsmith-config --from-file="$d"
   rm -f "$d"/*
   ```

   **Expected result:** `secret/langsmith-config created`.

   Create this Secret only once. It holds the API key salt and the JWT secret. If you create it again with new
   values, every existing API key and login session stops working. The values contain no newline on purpose: a
   newline in the license key makes the license check fail.

5. Create the connection Secrets. They hold user names and addresses, but no passwords, because the databases and
   the core cache use IAM authentication.

   ```bash
   kubectl -n langsmith create secret generic langsmith-postgres \
     --from-literal=connection_url="langsmith@$(out PostgresEndpoint):5432/langsmith?sslmode=require"
   kubectl -n langsmith create secret generic langsmith-redis \
     --from-literal=connection_url="rediss://$(out RedisIamUser)@$(out RedisEndpoint):6379"
   kubectl -n langsmith create secret generic langsmith-smithdb \
     --from-literal=host="$(out MetastoreEndpoint)" --from-literal=database=smithdb --from-literal=username=smithdb
   ```

6. Sandboxes on only: create the Secret `juicefs-config`. The JuiceFS address includes the password of the
   JuiceFS cache, which is in Secrets Manager.

   ```bash
   aws secretsmanager get-secret-value --secret-id "$(out JfsRedisSecretArn)" --query SecretString --output text \
     | jq -j --arg t "$(out JuicefsMetaUrlTemplate)" '.password as $p | $t | sub("<password>"; $p)' > "$d/metaurl"
   printf %s sandbox-juicefs > "$d/name"
   printf %s s3 > "$d/storage"
   printf %s "$(out JuicefsBucketUrl)" > "$d/bucket"
   kubectl -n langsmith create secret generic juicefs-config --from-file="$d"
   rm -f "$d"/*
   ```

7. Create the IAM database users `langsmith` (core PostgreSQL) and `smithdb` (metastore). Only the nodes can
   reach PostgreSQL, so a Job in the cluster does this with the RDS master passwords. First, copy the two master
   secrets into temporary Kubernetes Secrets. `jq` adds the address and the database name to each one.

   ```bash
   aws secretsmanager get-secret-value --secret-id "$(out PostgresMasterSecretArn)" --query SecretString --output text \
     | jq --arg h "$(out PostgresEndpoint)" \
       '{apiVersion:"v1",kind:"Secret",metadata:{name:"db-core-master",namespace:"langsmith"},stringData:(. + {host:$h,dbname:"langsmith"})}' \
     | kubectl apply -f -
   aws secretsmanager get-secret-value --secret-id "$(out MetastoreMasterSecretArn)" --query SecretString --output text \
     | jq --arg h "$(out MetastoreEndpoint)" \
       '{apiVersion:"v1",kind:"Secret",metadata:{name:"db-meta-master",namespace:"langsmith"},stringData:(. + {host:$h,dbname:"smithdb"})}' \
     | kubectl apply -f -
   ```

   Then run the Job. `sed` puts your registry into the image name. (The Job text has `$` signs that the shell
   must not change, so `REGISTRY` cannot go in directly.) The SQL is safe to run again. PostgreSQL 15 and later
   do not let new users create tables in the `public` schema, so the SQL gives the users that right.

   ```bash
   sed "s|__REGISTRY__|$REGISTRY|" <<'EOF' | kubectl apply -f -
   apiVersion: batch/v1
   kind: Job
   metadata:
     name: db-users
     namespace: langsmith
   spec:
     backoffLimit: 2
     activeDeadlineSeconds: 600
     template:
       spec:
         restartPolicy: Never
         securityContext: { runAsNonRoot: true, runAsUser: 70 }
         containers:
           - name: psql
             image: __REGISTRY__/docker.io/postgres:18-alpine
             securityContext: { allowPrivilegeEscalation: false, capabilities: { drop: [ALL] } }
             envFrom:
               - { prefix: CORE_, secretRef: { name: db-core-master } }
               - { prefix: META_, secretRef: { name: db-meta-master } }
             command: ["/bin/sh", "-ec"]
             args:
               - |
                 create_user() {  # host database master-user master-password iam-user
                   PGPASSWORD="$4" psql "host=$1 dbname=$2 user=$3 sslmode=require" -v ON_ERROR_STOP=1 -q <<SQL
                 DO \$\$ BEGIN
                   IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '$5') THEN CREATE USER "$5"; END IF;
                 END \$\$;
                 GRANT rds_iam TO "$5";
                 GRANT ALL PRIVILEGES ON DATABASE "$2" TO "$5";
                 GRANT ALL ON SCHEMA public TO "$5";
                 SQL
                   echo "user $5 ready in database $2"
                 }
                 create_user "$CORE_host" "$CORE_dbname" "$CORE_username" "$CORE_password" langsmith
                 create_user "$META_host" "$META_dbname" "$META_username" "$META_password" smithdb
   EOF
   kubectl -n langsmith wait --for=condition=complete job/db-users --timeout=300s
   kubectl -n langsmith logs job/db-users
   ```

   **Expected result:** `user langsmith ready in database langsmith` and `user smithdb ready in database smithdb`.

8. Delete the Job, the temporary Secrets and the private folder. The master passwords then are no longer in the
   cluster.

   ```bash
   kubectl -n langsmith delete job db-users
   kubectl -n langsmith delete secret db-core-master db-meta-master
   rm -rf "$d"
   ```

**Check:**

```bash
kubectl -n langsmith get secrets
```

**Expected result:** `langsmith-config`, `langsmith-postgres`, `langsmith-redis`, `langsmith-smithdb`, and
`juicefs-config` (sandboxes on).

## Step 9: Write the Helm values

**You need:** the variables from step 7, the hostname, and the email address of the first LangSmith admin.

`helm/values.yaml` has six placeholders. Fill them in with `envsubst` and write the result to `build/values.yaml`.
The `build/` folder is in `.gitignore`.

**Do:**

```bash
export LS_HOSTNAME=<Hostname>            # for example langsmith.corp.example.com, without https://
export LS_ADMIN_EMAIL=<your-email>       # the first LangSmith admin
export BLOB_BUCKET=$(out BlobBucketName) SMITHDB_BUCKET=$(out SmithdbBucketName)
mkdir -p build
export IMAGE_REGISTRY=$REGISTRY
envsubst '${IMAGE_REGISTRY} ${AWS_REGION} ${LS_HOSTNAME} ${LS_ADMIN_EMAIL} ${BLOB_BUCKET} ${SMITHDB_BUCKET}' \
  < helm/values.yaml > build/values.yaml
```

Use a real email domain for `LS_ADMIN_EMAIL`. LangSmith rejects special-use domains such as `.local`, and the
installation then fails.

Then edit `build/values.yaml` if your cluster stack is different from the defaults:

| Parameter of the cluster stack | Change in `build/values.yaml` |
|---|---|
| `EnableEnvoyGateway=false` | `gateway.enabled: false` |
| `EnableSandboxes=false` | `sandboxes.enabled: false`. See [REFERENCE.md, Turn sandboxes on or off](REFERENCE.md#turn-sandboxes-on-or-off). |
| Your registry needs credentials | Delete the `#` at the start of the `imagePullSecrets` lines and give your pull Secret |

**Check:**

```bash
grep -n '\${' build/values.yaml
grep -nE 'registry|hostname|initialOrgAdminEmail|bucket|region' build/values.yaml
```

**Expected result:** the first command shows no lines. The second command shows your registry, hostname, email,
bucket names and region.

## Step 10: Install the cluster add-ons

**You need:** step 9, and a path to the chart repositories (or the `.tgz` files).

**Do:**

1. Add the chart repositories:

   ```bash
   helm repo add eks https://aws.github.io/eks-charts
   helm repo add autoscaler https://kubernetes.github.io/autoscaler
   helm repo add langchain https://langchain-ai.github.io/helm
   helm repo update
   ```

2. Install the AWS Load Balancer Controller. It puts the IP addresses of the Envoy pods into the ALB target
   group. The pods cannot read the instance metadata, so you give the VPC and the region.

   ```bash
   helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller --version 3.7.1 \
     -n kube-system --wait \
     --set clusterName="$PREFIX" \
     --set region="$AWS_REGION" \
     --set vpcId="$(aws eks describe-cluster --name "$PREFIX" --query cluster.resourcesVpcConfig.vpcId --output text)" \
     --set serviceAccount.name=aws-load-balancer-controller \
     --set enableServiceMutatorWebhook=false \
     --set image.repository="$REGISTRY/public.ecr.aws/eks/aws-load-balancer-controller"
   ```

   `enableServiceMutatorWebhook=false` stops the controller from turning other `LoadBalancer` Services into NLBs.

3. Install the Cluster Autoscaler. It adds nodes, up to the `MaxSize` of each node group, when pods cannot be
   scheduled. An upgrade of LangSmith needs this: each Deployment starts its new pods before it stops the old ones.

   ```bash
   helm upgrade --install cluster-autoscaler autoscaler/cluster-autoscaler --version 9.59.0 \
     -n kube-system --wait \
     --set autoDiscovery.clusterName="$PREFIX" \
     --set awsRegion="$AWS_REGION" \
     --set rbac.serviceAccount.name=cluster-autoscaler \
     --set image.repository="$REGISTRY/registry.k8s.io/autoscaling/cluster-autoscaler" \
     --set image.tag=v1.36.2
   ```

4. Install Envoy Gateway and the gateway for LangSmith. Skip this item if `EnableEnvoyGateway=false`.

   ```bash
   helm upgrade --install eg oci://docker.io/envoyproxy/gateway-helm --version 1.10.1 \
     -n envoy-gateway-system --create-namespace --wait \
     --set global.images.envoyGateway.image="$REGISTRY/docker.io/envoyproxy/gateway:v1.10.1"
   kubectl apply -f - <<EOF
   # The ALB ends TLS and sends HTTP to Envoy on port 10080 (listener port 80 + 10000).
   # The Envoy Service is ClusterIP, with a fixed name, so that no extra load balancer is created.
   apiVersion: gateway.envoyproxy.io/v1alpha1
   kind: EnvoyProxy
   metadata:
     name: langsmith
     namespace: envoy-gateway-system
   spec:
     provider:
       type: Kubernetes
       kubernetes:
         envoyService:
           name: langsmith-envoy
           type: ClusterIP
         envoyDeployment:
           replicas: 2
           container:
             image: $REGISTRY/docker.io/envoyproxy/envoy:distroless-v1.40.2
   ---
   apiVersion: gateway.networking.k8s.io/v1
   kind: GatewayClass
   metadata:
     name: langsmith
   spec:
     controllerName: gateway.envoyproxy.io/gatewayclass-controller
     parametersRef:
       group: gateway.envoyproxy.io
       kind: EnvoyProxy
       name: langsmith
       namespace: envoy-gateway-system
   ---
   apiVersion: gateway.networking.k8s.io/v1
   kind: Gateway
   metadata:
     name: langsmith
     namespace: langsmith
   spec:
     gatewayClassName: langsmith
     listeners:
       - name: http
         protocol: HTTP
         port: 80
         allowedRoutes:
           namespaces:
             from: Same
   EOF
   ```

5. Connect the ALB target group to Envoy. The binding has no `networking` section, so the controller changes no
   security group. If the cluster stack created the internal group, it already lets the ALB reach the nodes on port
   10080. If you supplied the internal group, your network team's rule (row B of
   [Traffic inside the VPC](#network)) must allow it.

   ```bash
   kubectl apply -f - <<EOF
   apiVersion: elbv2.k8s.aws/v1beta1
   kind: TargetGroupBinding
   metadata:
     name: langsmith
     namespace: envoy-gateway-system
   spec:
     targetType: ip
     targetGroupARN: $(out TargetGroupArn)
     serviceRef:
       name: langsmith-envoy
       port: 80
   EOF
   ```

   - `EnableEnvoyGateway=false`: change the namespace to `langsmith`, and the Service name to
     `langsmith-frontend`.
   - `CreateLoadBalancer=false`: the stack has no target group. Give the ARN of your own target group, or skip
     this item if your entry point does not use one.

**Check:**

```bash
kubectl get pods -n kube-system -l app.kubernetes.io/name=aws-load-balancer-controller
kubectl get pods -n kube-system -l app.kubernetes.io/name=aws-cluster-autoscaler
kubectl get pods -n envoy-gateway-system
kubectl get gateway -n langsmith
kubectl get targetgroupbinding -A
```

**Expected result:** the pods show `Running`, and the Gateway shows `PROGRAMMED True`. The ALB targets become
healthy in step 11, after LangSmith is running.

## Step 11: Install LangSmith

**You need:** steps 8 to 10, and `build/values.yaml`.

**Do:** install the chart. The release name must be `langsmith` and the namespace `langsmith`, because the Pod
Identity associations expect these names.

```bash
helm upgrade --install langsmith langchain/langsmith --version 0.18.20 -n langsmith \
  -f build/values.yaml --timeout 30m --wait
```

With `params/prod.json`, also give the production values. They must come after `build/values.yaml`:

```bash
helm upgrade --install langsmith langchain/langsmith --version 0.18.20 -n langsmith \
  -f build/values.yaml -f helm/values-prod.yaml --timeout 30m --wait
```

Use the same files in every later `helm upgrade`. The first installation takes 10–20 minutes. The chart runs the
database migrations first.

The chart requests about 12 vCPU and 24 GiB on the general nodes. The default general node group
(4 × `m7i.xlarge`) has room for this. If you use fewer or smaller general nodes, some pods stay `Pending`.

With `helm/values.yaml` only, SmithDB runs one pod on its own node. Its update strategy is `Recreate`, so an upgrade
that changes SmithDB stops the old pod before it starts the new one. Traces are not available for that time. With
`helm/values-prod.yaml`, SmithDB runs as separate Deployments (see
[REFERENCE.md, Sizing](REFERENCE.md#sizing)).

**If it fails:**

| Symptom | Cause | Fix |
|---|---|---|
| Pods stay `Pending` with `Insufficient cpu` | The general nodes are too small | Raise `GeneralMinSize` or `GeneralInstanceType`, and deploy the cluster stack again. |
| Pods show `ImagePullBackOff` | An image is not in your registry at the expected path, or the nodes cannot pull from it | Run `kubectl -n langsmith describe pod <pod>` and read the image name in the events. Check that the image exists at that path ([Container images](#container-images)). |
| `platform-backend` logs `license key is unauthorized (HTTP 401 from beacon)` | The license key is wrong, or the nodes cannot reach `beacon.langchain.com` | Check the path with step 7 item 4. On a first installation only, delete the Secret `langsmith-config`. Do step 8 items 3 and 4 again, then `rm -rf "$d"`. Restart the pods: `kubectl -n langsmith rollout restart deployment`. |

**Check:**

```bash
helm status langsmith -n langsmith
kubectl get pods -n langsmith
aws elbv2 describe-target-health --target-group-arn "$(out TargetGroupArn)" \
  --query 'TargetHealthDescriptions[].TargetHealth.State'
```

**Expected result:** Helm shows `STATUS: deployed`. All pods show `Running` or `Completed`, and the targets show
`healthy`.

## Step 12: Check the installation

**You need:** step 11. Items 1 and 3 use `kubectl`, so run them on the admin machine. Items 2, 4 and 5 run from
any computer on the corporate network.

**Do:**

1. Check that every image came from your registry. This command prints each image that did not:

   ```bash
   kubectl get pods -A -o jsonpath='{range .items[*]}{range .spec.initContainers[*]}{.image}{"\n"}{end}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' \
     | sort -u | grep -v "^$REGISTRY/"
   ```

   **Expected result:** only the images of the EKS add-ons (`vpc-cni`, `coredns`, `kube-proxy`, the Pod Identity
   agent, the EBS CSI driver and `metrics-server`). EKS pulls them from ECR repositories that AWS owns.

2. Check the API through the ALB:

   ```bash
   curl -sS https://<Hostname>/api/v1/info
   ```

   **Expected result:** JSON with the LangSmith version. If your certificate comes from a private CA, add
   `--cacert <ca-file>`.

3. Get the first admin password. Log in at `https://<Hostname>` with `LS_ADMIN_EMAIL` and that password:

   ```bash
   kubectl get secret langsmith-config -n langsmith \
     -o jsonpath='{.data.initial_org_admin_password}' | base64 -d; echo
   ```

4. In LangSmith, create an API key (**Settings** > **API Keys**) and send a test trace, for example with the
   LangSmith SDK and `LANGSMITH_ENDPOINT=https://<Hostname>/api/v1`. The trace shows in the project
   `default`. If your certificate comes from a private CA, the Python SDK also needs the CA file: set
   `REQUESTS_CA_BUNDLE` and `SSL_CERT_FILE` to a file that holds your CA and the public CAs.

   This installation stores traces in SmithDB, without ClickHouse. To read runs from code, use
   `client.runs.query()`. The older `client.list_runs()` gets HTTP 501. See the
   [SmithDB SDK migration guide](https://docs.langchain.com/langsmith/smithdb-sdk-migration-query-runs).

5. Sandboxes on only: create a sandbox (**Sandboxes** > **New sandbox**, default image) and run `echo hello` in it.

**Result:** users open `https://<Hostname>` from the corporate network, and LangSmith opens.

## If a stack fails

For a new stack, `deploy.sh` turns off automatic rollback. If a resource fails, the stack stops in
`CREATE_FAILED`, and the resources that CloudFormation already created stay in place. You do not wait again for
RDS or EKS. A rollback would also keep the buckets (`DeletionPolicy: Retain`), and their fixed
names would make the next attempt fail with "already exists".

1. Find the first failure. Use the name of the stack that failed:

   ```bash
   aws cloudformation describe-stack-events --stack-name <Prefix>-<stack> \
     --query 'StackEvents[?contains(ResourceStatus, `FAILED`)].[LogicalResourceId,ResourceStatusReason]' --output table
   ```

2. Read the reason:

   | The reason contains | Probable cause | Fix |
   |---|---|---|
   | `AccessDenied`, `not authorized to perform` | A permission is missing | Give the named action to the named principal. With service roles, that is the service role. |
   | `/langsmith/<Prefix>/iam/` | The IAM stack is not complete, or the `Prefix` is different | Complete step 4 with the same parameter file. |
   | `No export named <Prefix>-...` | The base stack is not complete, or the `Prefix` is different | Complete step 5 with the same parameter file. |
   | A rule message, for example `needs CertificateArn` | A parameter combination is not valid | Set the parameter that the message names. This message shows in the `deploy.sh` output before the stack changes, not in the stack events. |
   | `NodeCreationFailure`, `Instances failed to join` | The nodes cannot reach the EKS API or the AWS APIs | Check the VPC endpoints (including `eks-auth`), the routes and the firewalls. |
   | `already exists` | A resource from an earlier deployment has the same name | Delete the old resource, or use a new `Prefix`. |
   | `service-linked role` | A service-linked role is missing | Create it with the command in step 3. |

3. Fix the cause, and run the same `deploy.sh` command again. CloudFormation continues from the failed resource.

If the second attempt also fails, the stack shows `UPDATE_FAILED`. Do items 1 to 3 again. Rollback stays off until
a deployment succeeds. Later updates use the normal automatic rollback. To start again from nothing, follow
[Delete the deployment](#delete-the-deployment).

## Change a deployment

1. Change the value in the parameter file.
2. Run `deploy.sh` for the stack that has the parameter. [REFERENCE.md, Parameters](REFERENCE.md#parameters)
   shows the stack of each parameter. Some parameters are in more than one stack, for example
   `BackupRetentionDays` (base and cluster) and `EnableSsmOnNodes` (IAM and base). For those, deploy each stack
   that has the parameter, in this sequence: IAM, base, cluster.

A parameter that is not in the file keeps the value it had at the last deployment, not the template default.
Thus a new default in a newer template does not change a stack that exists. Put the value in the parameter file.

The base stack cannot replace its internal security group while the cluster stack uses it. Do not change
`DataKmsKeyArn` after the first deployment: RDS, ElastiCache and EKS cannot change their key in place. See
[REFERENCE.md, KMS keys](REFERENCE.md#kms-keys).

## Delete the deployment

Delete in the reverse sequence. Some resources stay on purpose, so that you do not lose data by accident.

1. Uninstall LangSmith. The SmithDB cache volumes belong to the SmithDB pod, so the EBS CSI driver deletes them
   with the pod. CloudFormation does not know about these volumes, so do this before you delete the stacks.

   ```bash
   helm uninstall langsmith -n langsmith --wait
   kubectl get pvc -A
   ```

   **Expected result:** `No resources found`.

2. Delete the ALB connection and the controllers, in this sequence. The controller must still run while it deletes
   the `TargetGroupBinding`.

   ```bash
   kubectl delete targetgroupbinding langsmith -n envoy-gateway-system   # or -n langsmith if EnableEnvoyGateway=false
   kubectl delete gateway langsmith -n langsmith                         # if EnableEnvoyGateway=true
   kubectl delete gatewayclass langsmith                                 # if EnableEnvoyGateway=true
   helm uninstall eg -n envoy-gateway-system                             # if EnableEnvoyGateway=true
   helm uninstall aws-load-balancer-controller -n kube-system
   helm uninstall cluster-autoscaler -n kube-system
   kubectl delete namespace langsmith envoy-gateway-system --ignore-not-found
   ```

3. If `DeletionProtection=true`, set it to `false` in the parameter file. Then deploy the base stack and the
   cluster stack again. Deletion protection stops the deletion of RDS and the ALB.

4. Delete the stacks: cluster, base, IAM, and the deployer stack last (if you skipped step 3, there is no deployer
   stack). CloudFormation remembers the service role of each stack, so you do not set the role ARNs again. The
   deployer stack holds those service roles, so delete it only after the other stacks are gone.

   ```bash
   for s in cluster base iam deployer; do
     aws cloudformation delete-stack --stack-name "<Prefix>-$s"
     aws cloudformation wait stack-delete-complete --stack-name "<Prefix>-$s"
   done
   ```

   Each team deletes its own stacks. The base stack cannot be deleted while the cluster stack exists.

5. Delete the resources that stay:
   - **S3 buckets** (`blob`, `smithdb`, `sandbox`). They have no versioning, so one command empties and deletes
     each bucket:

     ```bash
     for b in blob smithdb sandbox; do
       aws s3 rb "s3://<Prefix>-<AccountId>-<Region>-$b" --force
     done
     ```

   - **RDS final snapshots**, when you do not need them.

To find the resources that stay, search for the tag `langsmith:prefix=<Prefix>`:

```bash
aws resourcegroupstaggingapi get-resources --tag-filters Key=langsmith:prefix,Values=<Prefix> \
  --query 'ResourceTagMappingList[].ResourceARN' --output text
```
