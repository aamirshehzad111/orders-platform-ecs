# Orders Platform: AWS ECS Fargate infrastructure and CI/CD

Two small microservices (**orders-api** in Python/Django, **notify-svc** in Node.js) running on
**Amazon ECS with Fargate** behind an HTTPS **Application Load Balancer**, with **RDS MySQL**, built
and deployed by **GitHub Actions**. All AWS infrastructure is **Terraform**, built mostly from
`terraform-aws-modules` registry modules.

> Only `infra/bootstrap` (state bucket, ECR repositories, CI roles) has been applied to a real AWS
> account. The staging and production stacks were planned but **not** applied (assignment rule: no
> AWS spend without approval). See [What was tested](#what-was-tested) for exactly what was and
> wasn't verified.

---

## Contents

1. [Repository layout](#repository-layout)
2. [Architecture](#architecture)
3. [AWS services used](#aws-services-used)
4. [Prerequisites](#prerequisites)
5. [Run locally (Docker Compose)](#run-locally-docker-compose)
6. [Provision AWS infrastructure](#provision-aws-infrastructure)
7. [Set up GitHub (variables, environments, approvals)](#set-up-github)
8. [Deploying the applications](#deploying-the-applications)
9. [CI/CD workflow](#cicd-workflow)
10. [Environment management](#environment-management)
11. [Security considerations](#security-considerations)
12. [Monitoring, logging and alerting](#monitoring-logging-and-alerting)
13. [Database backups and recovery](#database-backups-and-recovery)
14. [Rollback strategy](#rollback-strategy)
15. [Architectural decisions and trade-offs](#architectural-decisions-and-trade-offs)
16. [Estimated monthly cost](#estimated-monthly-aws-cost)
17. [What was tested](#what-was-tested)
18. [Known limitations](#known-limitations)
19. [Improvements with more time](#improvements-with-more-time)
20. [Before real production use](#before-real-production-use)
21. [Tear down](#tear-down)

---

## Repository layout

```
.
├── apps/
│   ├── orders-api/            Django app: /health, /orders (MySQL). Dockerfile, tests/, migrations
│   └── notify-svc/            Node.js app (no runtime deps): /health, /notify. Dockerfile, tests/
├── infra/                     Terraform root module (one codebase for both environments)
│   ├── bootstrap/             One-time: state bucket, ECR repos, CI roles (trusting GitHub OIDC)
│   ├── modules/
│   │   ├── networking/        VPC, 2 AZs, public/private/database subnets, IGW, NAT  (registry: vpc)
│   │   ├── alb/               ALB, HTTPS + redirect, target groups, ACM, DNS     (registry: alb, acm)
│   │   ├── compute/           ECS cluster, 2 Fargate services (one for_each module,
│   │   │                      settings in locals.tf), task definitions, log groups,
│   │   │                      IAM roles, CI deploy role                           (registry: ecs)
│   │   ├── database/          RDS MySQL, SG, backups, managed secret             (registry: rds)
│   │   └── monitoring/        SNS topic, CloudWatch alarms
│   └── environments/
│       ├── staging/           backend.hcl (state key) + terraform.tfvars
│       └── production/        backend.hcl (state key) + terraform.tfvars
├── scripts/                   deploy.sh, rollback.sh, smoke-test.sh (used by the pipelines)
├── .github/workflows/         pr.yml, main.yml, rollback.yml, ci-checks.yml (reusable)
├── docs/                      architecture.md (diagram, request flow, security boundaries)
│                              and {staging,production}-plan.txt (terraform plan output)
├── docker-compose.yml         Local stack: MySQL + orders-api + notify-svc
├── RUNBOOK.md                 Failed deployment and database recovery procedures
└── README.md
```

Differences from the suggested structure:
- `bitbucket-pipelines.yml` is replaced by `.github/workflows/` (GitHub Actions is allowed).
- There is an extra `infra/bootstrap` stack for the account-level resources both environments share
  (state bucket, ECR, CI roles).

## Architecture

![Architecture diagram](docs/architecture.png)

Drawn with the official AWS architecture icons. Full explanation: **[docs/architecture.md](docs/architecture.md)**.

```
                  Internet
                     │  80 (301 → 443), 443 (ACM TLS)
          ┌──────────▼───────────┐  public subnets (AZ a, AZ b)
          │  Application LB      │  /orders* → TG orders-api  (IP targets, port 8000)
          │                      │  /notify* → TG notify-svc  (IP targets, port 3000)
          └──────────┬───────────┘
                     │ only from the ALB security group
   ┌─────────────────▼──────────────────────┐  private subnets (AZ a, AZ b)
   │ ECS cluster (Fargate)                  │──► NAT GW ──► internet (ECR, Secrets Manager, CloudWatch)
   │  orders-api service   notify-svc svc   │
   │  (own SG)             (own SG)         │  logs: awslogs driver ─► CloudWatch Logs
   └─────────────────┬──────────────────────┘
                     │ 3306 only from the orders-api security group
          ┌──────────▼───────────┐  database subnets (no internet route)
          │ RDS MySQL 8.4        │  encrypted, automated backups, Multi-AZ in production
          └──────────────────────┘
```

## AWS services used

| Service | Purpose |
|---|---|
| VPC, subnets, IGW, NAT gateway, route tables | Network isolation across 2 AZs. Private workloads reach the internet only outbound, through NAT. |
| ECS with Fargate | Runs each microservice as its own ECS service and task definition in private subnets. No servers to manage. |
| Application Load Balancer | Public HTTPS entry point, path routing, health checks. |
| ACM + Route 53 | TLS certificate (DNS-validated) and the `A`/alias record for the domain. |
| ECR | Private image registry with immutable tags and scan-on-push. |
| RDS for MySQL | Orders database: private, encrypted, automated backups, PITR. |
| Secrets Manager | RDS-managed master user password, injected into the orders-api container by ECS. |
| IAM + GitHub OIDC | Least-privilege roles for tasks and pipelines, with no static keys. |
| CloudWatch Logs / Alarms, SNS | App logs, alarms, alert fan-out. |
| KMS | Encryption for RDS and SNS. |
| S3 | Terraform remote state (versioned, encrypted, native S3 locking). |

## Prerequisites

Local tools:

| Tool | Version used | Needed for |
|---|---|---|
| Docker + Docker Compose v2 | 24+ | local stack, image builds |
| Python | 3.12 | orders-api tests (optional, Docker is enough) |
| Node.js | 22 | notify-svc tests (optional) |
| Terraform | >= 1.10 (CI uses 1.13.5) | infrastructure (`use_lockfile` needs 1.10+) |
| AWS CLI | v2 | infrastructure, manual deploys and checks |
| jq | any | `scripts/deploy.sh` (preinstalled on GitHub runners) |
| GitHub CLI `gh` | optional | setting repo variables from the terminal |

AWS / DNS prerequisites:
- An AWS account and an IAM principal that can create VPC, ECS, RDS, IAM, ELB, ACM, Route 53, ECR,
  S3, CloudWatch, SNS and KMS resources. This is used for `terraform apply` from your machine.
- **A domain in a Route 53 public hosted zone.** The ALB's HTTPS listener needs an issued ACM certificate,
  and Terraform validates it through DNS records in that zone. You need the **hosted zone ID** and a
  name per environment, for example `staging.example.com` and `app.example.com`.
  If your domain is registered elsewhere, create a Route 53 hosted zone for it (or a subdomain) and
  point the registrar's NS records at it first.

---

## Run locally (Docker Compose)

```bash
# 1. Local credentials (git-ignored)
cp .env.example .env            # edit the passwords if you like

# 2. Build and start MySQL, the migration job, orders-api and notify-svc
docker compose up -d --build
docker compose ps               # mysql/orders-api/notify-svc "healthy", orders-migrate "Exited (0)"

# 3. Test the endpoints
curl -s localhost:8000/health   # {"status": "ok", "service": "orders-api"}
curl -s localhost:8000/orders   # 4 sample orders read from MySQL
curl -s localhost:3000/health   # {"status":"ok","service":"notify-svc"}
curl -s localhost:3000/notify
curl -s -X POST localhost:3000/notify -d '{"channel":"email"}'

# 4. Every request to notify-svc is logged as JSON
docker compose logs notify-svc

# 5. Both containers run as non-root
docker compose exec orders-api id   # uid=10001(app)
docker compose exec notify-svc id   # uid=1000(node)

# 6. Graceful shutdown check (both exit 0 on SIGTERM), then clean up
docker compose stop && docker compose ps -a
docker compose down -v
```

`orders-migrate` runs `python manage.py migrate`. That creates the `orders` table and inserts the
sample rows (`apps/orders-api/orders/migrations/`). `apps/orders-api/db/schema.sql` shows the
resulting schema for reference. On ECS the same command runs as a one-off task during each deploy.

### Unit tests and lint without Docker

```bash
# orders-api (tests use SQLite in memory so they need no database server)
cd apps/orders-api
python3.12 -m venv .venv && . .venv/bin/activate
pip install -r requirements-dev.txt
ruff check . && ruff format --check .
DB_ENGINE=sqlite python manage.py test tests -v 2
deactivate && cd ../..

# notify-svc
cd apps/notify-svc
npm ci
npm run lint
npm test
cd ../..
```

---

## Provision AWS infrastructure

> These steps create billable resources (about $360/month for both environments while they run;
> see [cost](#estimated-monthly-aws-cost)). Destroy them when you're done: see [Tear down](#tear-down).

### Plan only (no AWS resources created, no cost)

The assignment only needs `terraform plan` output. A plan only *reads* from AWS, so any credentials
with read access work. You don't need a state bucket or a real domain (the placeholder zone ID is
fine for a plan).

Create the file `infra/backend_override.tf` with this content (it is git-ignored by the
`*_override.tf` rule, and makes Terraform keep state locally for the plan):

```hcl
terraform {
  backend "local" {}
}
```

Then:

```bash
aws sts get-caller-identity                     # check which AWS account you're using
export TF_VAR_github_sub_prefix=$(gh api repos/OWNER/REPO/actions/oidc/customization/sub --jq .sub_claim_prefix)   # see Step 0
cd infra
terraform init
terraform fmt -check -recursive
terraform validate
terraform plan -var-file=environments/staging/terraform.tfvars    -no-color | tee staging-plan.txt
terraform plan -var-file=environments/production/terraform.tfvars -no-color | tee production-plan.txt
cd bootstrap                                    # bootstrap uses local state already
terraform init
terraform validate
terraform plan -no-color | tee bootstrap-plan.txt
cd ../..
```

Delete `infra/backend_override.tf` afterwards. Don't run `apply` unless you want to create (and pay
for) the resources.

### Step 0: set your values

Edit these placeholders before running anything:

| File | Value |
|---|---|
| `infra/environments/staging/terraform.tfvars` | `domain_name`, `route53_zone_id`, optional `alarm_email` |
| `infra/environments/production/terraform.tfvars` | same |
| `infra/environments/*/backend.hcl` and tfvars | `aws_region`, `azs` and the subnet CIDRs if not `us-east-1` |

The GitHub repo is not stored in any Terraform file. The OIDC roles need the subject prefix GitHub
puts in its tokens, so export it once in your shell before running Terraform locally:

```bash
export TF_VAR_github_sub_prefix=$(gh api repos/OWNER/REPO/actions/oidc/customization/sub --jq .sub_claim_prefix)
```

In the pipeline, `pr.yml` builds the same value from the GitHub context, so nothing needs to be set there.

### Step 1: bootstrap (once per AWS account)

`infra/bootstrap` creates what both environments share: the S3 state bucket, the two ECR
repositories, the read-only `terraform plan` role and the ECR push role. Both roles trust the
account's GitHub OIDC provider. AWS allows only one per account and other projects usually share it,
so bootstrap reads it instead of creating it. If your account doesn't have one yet, create it once:
`aws iam create-open-id-connect-provider --url https://token.actions.githubusercontent.com --client-id-list sts.amazonaws.com`.
It keeps its own state locally, because the state bucket doesn't exist yet (chicken and egg).

```bash
export AWS_PROFILE=<your-admin-profile>      # or any other way of providing credentials locally
cd infra/bootstrap
terraform init
terraform apply
terraform output                               # keep these values for the GitHub setup
cd ../..
```

### Step 2: push the first images

The ECS task definitions need an image that exists in ECR. Set up the GitHub repository variables
(see [Set up GitHub](#set-up-github), step 2) and push to `main`: the **build & push images** job
pushes `orders-api:<sha>` and `notify-svc:<sha>`. The deploy jobs fail at this point because the
environments don't exist yet; that's expected. Note the commit SHA.

### Step 3: staging

```bash
cd infra
terraform -chdir=bootstrap output -raw state_bucket      # prints the bucket name

terraform init -reconfigure -backend-config=environments/staging/backend.hcl -backend-config="bucket=<state bucket>"
terraform plan -var-file=environments/staging/terraform.tfvars -var="image_tag=<sha from step 2>" -out=staging.tfplan
terraform apply staging.tfplan                 # ~15 min (RDS takes most of it)
terraform output
```

### Step 4: production

Same code, different state key and variables:

```bash
terraform init -reconfigure -backend-config=environments/production/backend.hcl -backend-config="bucket=<state bucket>"
terraform plan -var-file=environments/production/terraform.tfvars -var="image_tag=<sha from step 2>" -out=production.tfplan
terraform apply production.tfplan
cd ..
```

Always run `init -reconfigure` with the right `backend.hcl` before switching environments. The
state key in `backend.hcl` is what keeps the environments apart.

`image_tag` is only used for the **first** task definition. After that the pipeline deploys new tags
by registering new task definition revisions; the ECS module always uses the newest revision, so a
later `terraform apply` does not roll the image back.

---

## Set up GitHub

You need **no GitHub secrets at all**. GitHub Actions authenticates to AWS with **OIDC**, so there
are no access keys to store. The pipelines only need *variables* (ARNs and names, which aren't
sensitive) and two **Environments**.

### 1. Push the code

```bash
git init && git add . && git commit -m "Initial commit: orders platform on ECS"
git branch -M main
git remote add origin git@github.com:<you>/<repo>.git
git push -u origin main
```


### 2. Repository variables (Settings → Secrets and variables → Actions → Variables)

| Variable | Value (from `terraform -chdir=infra/bootstrap output`) |
|---|---|
| `AWS_REGION` | e.g. `us-east-1` |
| `TF_STATE_BUCKET` | `state_bucket` |
| `TF_PLAN_ROLE_ARN` | `terraform_plan_role_arn` |
| `ECR_PUSH_ROLE_ARN` | `ecr_push_role_arn` |
| `ECR_REGISTRY` | `ecr_registry` (e.g. `123456789012.dkr.ecr.us-east-1.amazonaws.com`) |

With the GitHub CLI:

```bash
cd infra/bootstrap
gh variable set AWS_REGION        --body "us-east-1"
gh variable set TF_STATE_BUCKET   --body "$(terraform output -raw state_bucket)"
gh variable set TF_PLAN_ROLE_ARN  --body "$(terraform output -raw terraform_plan_role_arn)"
gh variable set ECR_PUSH_ROLE_ARN --body "$(terraform output -raw ecr_push_role_arn)"
gh variable set ECR_REGISTRY      --body "$(terraform output -raw ecr_registry)"
cd ../..
```

### 3. Environments (Settings → Environments)

Create two environments, **`staging`** and **`production`**:

- **production**: tick **Required reviewers** and add yourself or your team. This is the manual approval gate.
  Optionally tick *Prevent self-review*.
- **Both**: under *Deployment branches and tags*, choose **Selected branches** → `main`.
  Only `main` can deploy, so a feature branch can't reach production.

Then add these **environment variables** to each environment (values from that environment's
`terraform output`):

| Variable | Terraform output |
|---|---|
| `AWS_REGION` | `aws_region` |
| `ECS_CLUSTER_NAME` | `cluster_name` |
| `DEPLOY_ROLE_ARN` | `deploy_role_arn` |
| `APP_URL` | `app_url` (e.g. `https://staging.example.com`) |

With the GitHub CLI (after `terraform init` for that environment, from `infra/`):

```bash
gh variable set AWS_REGION       --env staging --body "$(terraform output -raw aws_region)"
gh variable set ECS_CLUSTER_NAME --env staging --body "$(terraform output -raw cluster_name)"
gh variable set DEPLOY_ROLE_ARN  --env staging --body "$(terraform output -raw deploy_role_arn)"
gh variable set APP_URL          --env staging --body "$(terraform output -raw app_url)"
# then the same four lines with --env production, after init for production
```

The database host and secret ARN are not needed in GitHub: Terraform writes them into the task
definition.

### 4. Protect `main` (recommended)

Settings → Branches → add a rule for `main`: require a pull request and require the status checks
from the **pull-request** workflow.

---

## Deploying the applications

### Through the pipelines (normal path)

| What you do | What runs |
|---|---|
| Open a PR into `main` | **pull-request**: lint, unit tests, Docker builds, non-root check, Trivy image scan, `terraform fmt` / `validate`, and `terraform plan` for staging and production (posted to the job summary and uploaded as an artifact). Nothing is deployed. |
| Merge the PR (push to `main`) | **main**: tests → build, Trivy scan and push `orders-api:<sha>` and `notify-svc:<sha>` to ECR → deploy to staging (migrations, rolling update) → smoke tests → **waits for approval** → deploys the *same* `<sha>` images to production → verifies production. |
| Actions → **rollback** → Run workflow | Rolls an environment back to the previous (or a chosen) task definition revision, then runs the smoke tests. Production needs approval here too. |

To try it end to end:

```bash
git checkout -b test-pipeline
echo "# test" >> apps/notify-svc/README.md
git add . && git commit -m "Test the PR pipeline" && git push -u origin test-pipeline
# open the PR on github.com, watch the pull-request workflow, then merge it
# approve production under Actions → the main run → "Review deployments"
```

### What `scripts/deploy.sh` does

1. For each service, copies its current task definition, changes only the image tag, and registers
   it as a new **revision**.
2. Runs **`python manage.py migrate`** once as a one-off Fargate task with the new orders-api image
   (same subnets and security group as the service). If it fails, nothing is deployed.
3. Points both services at their new revision (`aws ecs update-service`). ECS does a **rolling
   update**: it starts new tasks, waits until they pass the ALB health check, then stops the old ones.
4. Waits until both services are stable, then checks they really run the new revisions (if the
   **deployment circuit breaker** rolled back, the job fails).

### Manually from your machine

```bash
export AWS_REGION=us-east-1 ECS_CLUSTER_NAME=orders-platform-staging
export ECR_REGISTRY=<ecr_registry output of infra/bootstrap>
scripts/deploy.sh staging <git-sha>      # the tag must already exist in ECR
scripts/smoke-test.sh https://staging.example.com
```

### Verify a deployment on AWS

```bash
aws ecs describe-services --cluster orders-platform-staging \
  --services orders-platform-staging-orders-api orders-platform-staging-notify-svc \
  --query "services[].{name:serviceName,running:runningCount,desired:desiredCount,taskDef:taskDefinition,rollout:deployments[0].rolloutState}"

curl -I http://staging.example.com/orders        # 301 → https
curl -s https://staging.example.com/orders       # data from RDS
curl -s https://staging.example.com/notify
curl -s -o /dev/null -w "%{http_code}\n" https://staging.example.com/other   # 404 (ALB default rule)

# Logs (one group per service and environment)
aws logs tail /ecs/orders-platform-staging/notify-svc --follow
aws logs tail /ecs/orders-platform-staging/orders-api --since 15m
```

---

## CI/CD workflow

```
PR ──► ci-checks (lint, tests, docker build, non-root check, trivy scan)
   └─► terraform fmt ─► validate ─► plan (staging + production, read-only role)

main ─► ci-checks ─► build ─► trivy scan ─► push :<git-sha> ─► deploy staging ─► smoke tests
                                                                    │ (fail → rollback.sh)
                                                                    ▼
                                                 manual approval (GitHub Environment "production")
                                                                    ▼
                                                deploy production (same :<git-sha>) ─► verify ─► (fail → rollback)
```

- **Immutable versions:** images are tagged with the full Git commit SHA. ECR tag immutability is
  on, so a tag can never point to different content. `latest` is never used.
- **Same artifact in both environments:** production deploys the exact tag that staging tested. ECR is
  shared, so nothing is rebuilt or re-pushed.
- **Database migrations:** run as a one-off ECS task **before** the rolling update, with the new
  image. Django skips migrations that were already applied, so this is safe on every deploy.
- **Concurrency:** `main` deployments are serialized (`concurrency: deploy-main`) and never cancelled
  halfway.
- **No silent failures:** every `run` step uses `bash -e -o pipefail`, so a failing command inside a
  pipe (for example `terraform plan | tee plan.txt`) fails the step. Jobs that need AWS check their
  GitHub variables first and fail with the missing name instead of being skipped.
- **Supply chain:** the Trivy action is pinned to a full commit SHA, workflow inputs reach scripts only
  through environment variables.

Pipeline security:

| Requirement | How |
|---|---|
| OIDC instead of keys | `aws-actions/configure-aws-credentials` + `id-token: write`. There are no AWS secrets in GitHub or in the repo. |
| Environment-specific permissions | Separate deploy role per environment. Its trust policy requires `sub = <github_sub_prefix>:environment:<env>`, where the prefix is GitHub's ID-based repo subject (`repo:OWNER@OWNER_ID/REPO@REPO_ID`). It may only update the two ECS services of *that* environment and run the migration task in *that* cluster. |
| Manual approval | Required reviewers on the `production` GitHub Environment. |
| Unauthorized prod deploys | Only jobs in the `production` environment can assume the prod role. That environment only accepts `main` and needs a reviewer. PR workflows only get the read-only plan role. |
| Least privilege | Plan role: `ReadOnlyAccess`. Push role: push to two ECR repos, from `main` only. Deploy role: update two services, register task definitions, run the migration task, and pass only that environment's task roles to ECS. |

---

## Environment management

- **One Terraform codebase** (`infra/`) for both environments. Each environment only has
  `backend.hcl` (its own state key) and `terraform.tfvars` (its own settings).
- **Separate state:** `s3://<bucket>/staging/terraform.tfstate` and `.../production/terraform.tfstate`,
  in a versioned bucket with SSE encryption, TLS-only access, and **S3 native state locking**
  (`use_lockfile = true`, so no DynamoDB table is needed).
- **Fully separate stacks:** each environment has its own VPC (different CIDRs), ECS cluster, RDS, ALB,
  log groups, alarms and deploy role. Only the state bucket, ECR and the two CI roles
  are shared; `infra/bootstrap` creates them once.
- **Naming and tagging:** every resource is named `orders-platform-<env>[-component]`, and the
  provider `default_tags` add `Project`, `Environment` and `ManagedBy=terraform` everywhere.

| Setting | staging | production |
|---|---|---|
| VPC CIDR | 10.10.0.0/16 | 10.20.0.0/16 |
| Subnets (public / private / database, one per AZ) | 10.10.1-2.0/24 / 10.10.11-12.0/24 / 10.10.21-22.0/24 | 10.20.1-2.0/24 / 10.20.11-12.0/24 / 10.20.21-22.0/24 |
| NAT gateways | 1 (cost) | 1 per AZ (HA) |
| Tasks per service (`ecs_services` map) | 2 | 3 |
| orders-api task size | 0.25 vCPU / 512 MiB | 0.5 vCPU / 1 GiB |
| notify-svc task size | 0.25 vCPU / 512 MiB | 0.25 vCPU / 512 MiB |
| RDS class | db.t4g.micro, single-AZ | db.t4g.small, **Multi-AZ** |
| RDS storage | 20 GiB gp3 | 50 GiB gp3 (autoscaling to 2x) |
| Backup retention | 7 days | 14 days |
| Deletion protection (RDS, ALB) | off | on |
| Log retention | 14 days | 30 days |

## Security considerations

- **Network:** only the ALB is public. ECS tasks and RDS live in private and database subnets with
  no public IPs. Database subnets have no route to the internet. There's no SSH and no servers:
  Fargate runs the tasks.
- **Security groups:** ALB SG allows 80/443 from the internet, and can only send to the two service
  SGs on their app ports. Each service has **its own** SG that accepts its port only from the ALB SG,
  and may only send HTTPS (443, for ECR, Secrets Manager and CloudWatch through NAT). Only the
  orders-api SG may also send 3306, and only to the RDS SG, which accepts 3306 **only from the
  orders-api SG**, so notify-svc can't reach the database even on the network level.
- **Secrets:** `manage_master_user_password = true` makes RDS generate the password and keep it in
  Secrets Manager. Terraform state only holds the secret's ARN, never the value. The orders-api
  task definition references it under `secrets`, so **ECS injects `DB_USER` and `DB_PASSWORD` into
  the container at start**. Locally the password comes from a git-ignored `.env`.
- **Separate execution and application roles:** each service has a **task execution role** (used by
  ECS to pull the image, write logs and, for orders-api only, read the one DB secret) and a separate
  **task role** (used by the app code; it has no permissions because neither app calls AWS APIs).
  notify-svc's roles can't read any secret.
- **Containers:** multi-stage builds, slim/alpine bases, no build tools in the final image, non-root
  users (10001 / 1000, also set in the task definitions), read-only root filesystem (orders-api gets a
  small writable `/tmp` volume), all Linux capabilities dropped. No credentials are baked into images.
- **Image scanning:** Trivy scans both images on every PR and again right before the push on `main`
  (the exact image that gets deployed), and fails on HIGH or CRITICAL vulnerabilities that have a fix
  available. ECR also scans each image on push.
- **Encryption:** RDS storage (KMS), S3 state (SSE-S3 + TLS-only bucket policy), SNS (KMS), ECR,
  TLS 1.2+/1.3 at the ALB.
- **Logging hygiene:** apps log method, path, status and duration only, never headers, bodies or
  credentials.
- **Wildcards:** `Resource: "*"` is used only where AWS doesn't support resource-level permissions:
  `ecr:GetAuthorizationToken`, `ecs:RegisterTaskDefinition` / `DescribeTaskDefinition` /
  `ListTaskDefinitions`, and the ECR-pull / log-write statements of the task execution roles (the
  same as AWS's `AmazonECSTaskExecutionRolePolicy`). The PR plan role uses AWS's `ReadOnlyAccess`.

## Monitoring, logging and alerting

**Logging**
- Both apps write **structured JSON** to stdout. The **awslogs** log driver in each task definition
  sends it to **one log group per service per environment**:
  `/ecs/orders-platform-<env>/orders-api` and `/ecs/orders-platform-<env>/notify-svc`.
- Terraform (the ECS service module) creates those groups with retention (14 days staging / 30 days
  production). RDS error/slow-query logs also go to CloudWatch with the same retention.

**Alarms** (`infra/modules/monitoring`). All alarms notify the `orders-platform-<env>-alerts` SNS topic,
on both ALARM and OK:

| Alarm | Metric | Threshold | Evaluation | Why |
|---|---|---|---|---|
| `<svc>-5xx-rate` (per service) | `HTTPCode_Target_5XX_Count / RequestCount × 100` | > 5 % | 3 of 5 one-minute periods | Using a rate instead of a count keeps quiet hours from triggering on a single error and still catches a real regression within ~3 minutes. |
| `<svc>-unhealthy-targets` | `UnHealthyHostCount` (max) | ≥ 1 | 3 consecutive minutes | With 15 s health checks and 3 failures to mark unhealthy, 3 minutes ignores brief flaps during rolling deployments. Missing data counts as breaching. |
| `<svc>-high-cpu` (per service) | ECS `CPUUtilization` of the service (avg) | > 80 % | 3 × 5 min | A sustained 15 minutes means it's time to scale or investigate, not a short spike. |
| `rds-high-cpu` (optional) | RDS `CPUUtilization` | > 80 % | 3 × 5 min | Same reasoning as the service CPU alarm. |
| `rds-low-storage` (optional) | `FreeStorageSpace` | < 2 GiB | 5 min | Gives time to act before storage autoscaling limits or writes fail. |

**Alert delivery:** set `alarm_email` in tfvars to subscribe an e-mail address to the SNS topic (the
recipient must confirm it). For a team, subscribe the topic to **AWS Chatbot → Slack/Teams** or to a
PagerDuty/Opsgenie HTTPS endpoint so production alarms page the on-call engineer and staging alarms
go to a channel.

## Database backups and recovery

- **Automated backups** are on, with **7 days (staging)** and **14 days (production)** of retention.
  - *Why 7 days for staging:* this covers recovering from a bad migration or test-data mistake found
    within a sprint week, at minimal cost.
  - *Why 14 days for production:* this covers problems found late (over a weekend, or after a two-week
    sprint/release cycle) while keeping backup storage small. Longer-term or compliance retention
    belongs in AWS Backup or manual snapshots, not PITR (which is capped at 35 days).
- **Point-in-time recovery (PITR):** RDS keeps daily snapshots plus transaction logs (uploaded about
  every 5 minutes), so you can restore to any second inside the retention window. A restore always
  creates a **new** instance. Step-by-step commands are in [RUNBOOK.md](RUNBOOK.md#scenario-2-database-failure-or-data-loss).
- **RPO / RTO (assumptions: under 50 GiB of data, restore in the same region, an on-call engineer
  following the runbook):**

  | Failure | RPO | RTO |
  |---|---|---|
  | Production AZ / instance failure | ~0 (Multi-AZ synchronous standby) | 1–2 min automatic failover, same endpoint |
  | Data loss or corruption (PITR) | ≤ 5 min (log upload interval) | ~30–60 min: 15–40 min restore + ~10 min verify and cut-over |
  | Staging instance failure | ≤ 5 min | ~30–60 min (single-AZ, restore needed) |

- **How the application reconnects:** Django opens connections with `CONN_MAX_AGE=60` and
  `CONN_HEALTH_CHECKS=True`, so it drops broken connections and reconnects on the next request.
  - After a Multi-AZ failover, the DNS endpoint stays the same, so nothing changes.
  - After a PITR restore to a new instance, the simplest cut-over is to rename the instances so the
    restored one takes the original identifier and endpoint, then force a new deployment of
    orders-api (`aws ecs update-service --force-new-deployment`). The runbook covers this and how to
    keep the password in sync with the existing secret.

## Rollback strategy

| | How |
|---|---|
| **Identify the previous good version** | Every deploy registers a new task definition revision per service. `aws ecs list-task-definitions --family-prefix orders-platform-production-orders-api --sort DESC` lists them; `aws ecs describe-task-definition --task-definition <family>:<rev>` shows the image tag (git SHA). ECR keeps the last 50 images, all immutable. |
| **Automatic rollback (rollout)** | The ECS **deployment circuit breaker** (`rollback = true`): if the new tasks keep failing to start or fail the ALB health checks, ECS stops the deployment and goes back to the last working revision. Old tasks keep serving meanwhile (minimum healthy 100 %). `deploy.sh` notices and fails the job. |
| **Automatic rollback (smoke tests)** | If the rollout succeeds but the post-deploy smoke tests fail, the pipeline runs `scripts/rollback.sh <env>` (previous revision). |
| **Manual rollback, pipeline** | Actions → **rollback** → pick an environment and optionally a revision number. Production requires approval. Smoke tests run afterwards. |
| **Manual rollback, CLI** | `export AWS_REGION=us-east-1 ECS_CLUSTER_NAME=orders-platform-production; scripts/rollback.sh production [revision]`. To pin a specific older SHA instead: `scripts/deploy.sh production <old-sha>`. |
| **Verify** | `aws ecs describe-services ...` (running = desired, rollout `COMPLETED`), `scripts/smoke-test.sh <url>`, ALB target health, and the alarms returning to OK. |

No rollback ever rebuilds an image. It only points the services at an older task definition, which
references an existing immutable tag.

**Database schema changes and rollback.** Rolling back the application does **not** roll back
the database. Migrations run before the new version starts, and are not undone on rollback. So the
old code must keep working with the new schema, and schema changes have to be **backward
compatible** (expand/contract):
1. *Expand:* add new nullable columns or tables, and deploy code that writes both shapes.
2. *Migrate data,* then switch reads.
3. *Contract:* drop old columns only in a later release, after the previous version can no longer
   be rolled back to.

A destructive migration (drop/rename a column the old code reads) makes an app rollback crash.
The only recovery then is a PITR restore, which loses data written since. Take a manual snapshot
before any risky migration (`aws rds create-db-snapshot`).

---

## Architectural decisions and trade-offs

| Decision | Why | Trade-off |
|---|---|---|
| **ECS with Fargate** | Recommended by the assignment. No servers or cluster to manage, no control-plane fee, per-service security groups, rolling deployments and automatic rollback (circuit breaker) built in. | Less portable than Kubernetes, fewer ecosystem tools. Fargate costs more per vCPU than EC2 at high, steady load. |
| **One ECS cluster per environment** | Clear separation of staging and production (IAM scope, alarms, naming). | None worth mentioning: ECS clusters are free. |
| **Registry modules** (vpc, ecs, rds, alb, acm, ecr, s3-bucket) behind thin local wrappers | Battle-tested, less code to review, and versions are pinned. The wrappers expose only what the project needs. | You have to know each module's inputs, and major upgrades need care. |
| **Terraform creates the first task definition, the pipeline deploys new revisions** | Infrastructure and app releases are separate: a deploy doesn't need Terraform, and Terraform doesn't fight the pipeline (the ECS module always uses the newest revision). | Two tools touch the task definition. A change to the container definition in Terraform registers a revision with the `image_tag` variable, so pass the current tag when applying such a change. |
| **RDS-managed master secret, injected by ECS** | The password is never in Git, Terraform code or state, and the app needs no AWS SDK code. | The app uses the master user, and a rotated password reaches tasks only when they restart. |
| **Migrations as a one-off ECS task before the rollout** | Runs once, with the new image, in the same network as the service. If it fails, nothing is deployed. | The old version runs against the new schema during the rollout, so migrations must be backward compatible (expand/contract). |
| **awslogs driver** (no log router sidecar) | Simplest way to get per-service log groups with retention; no extra containers. | No log filtering/routing to other destinations. FireLens would add that. |
| **Fixed task counts, no autoscaling** | Simple and predictable for an assignment. | No automatic scale-out under load (see improvements). |
| **S3 native locking** (`use_lockfile`) | No DynamoDB table needed; DynamoDB locking is deprecated in recent Terraform. | Needs Terraform ≥ 1.10. |

## Estimated monthly AWS cost

On-demand prices for **us-east-1**, 730 h/month, light traffic, excluding tax, free tier and data
transfer out. These are estimates. Check them with the [AWS Pricing Calculator](https://calculator.aws/).
Fargate: $0.04048 per vCPU-hour and $0.004445 per GB-hour.

| Item | Staging | Production |
|---|---|---|
| Fargate tasks | 4 × (0.25 vCPU, 0.5 GB) = $36 | orders-api 3 × (0.5 vCPU, 1 GB) = $54, notify-svc 3 × (0.25 vCPU, 0.5 GB) = $27 → $81 |
| NAT gateway ($0.045/h + ~10 GB processed) | 1 × $33 = $33 | 2 × $33 = $66 |
| ALB ($0.0225/h + ~1 LCU) | $22 | $25 |
| RDS MySQL | db.t4g.micro single-AZ $12 + 20 GiB $2 = $14 | db.t4g.small Multi-AZ $47 + 50 GiB Multi-AZ $12 = $59 |
| RDS backups | ≈ $0 (within free allowance = DB size) | ≈ $1–3 |
| CloudWatch logs (~2–5 GB) + ~8 alarms | ~$4 | ~$6 |
| Secrets Manager, KMS keys, SNS, Route 53 zone | ~$3 | ~$3 |
| **Subtotal** | **≈ $112** | **≈ $242** |
| Shared: ECR (~5 GB), S3 state | ~$1 | |
| **Total, both environments** | | **≈ $355 / month** |

Ways to reduce cost: scale staging to 0 tasks outside working hours, Fargate Spot for staging,
Compute Savings Plans for production, VPC endpoints instead of NAT for ECR/S3/CloudWatch traffic.

---

## What was tested

| Check | Status |
|---|---|
| orders-api lint (ruff) and unit tests (4 tests) | Passed |
| notify-svc lint (eslint) and unit tests (7 tests) | Passed |
| Both Docker images build (multi-stage) | Passed |
| Containers run as non-root (uid 10001 / 1000) | Passed |
| Trivy image scan (same settings as CI: HIGH/CRITICAL, fixable only), run locally with Trivy 0.69.3 | Passed: All app dependency findings fixed (Django 5.2.19, cryptography 50.0.2, npm removed from the notify-svc image): 0 left. 3 OS package findings (libzstd1, libssl3/libcrypto3) are fixed by the `apt-get upgrade` / `apk upgrade` lines in the Dockerfiles; confirmed by the green Trivy jobs in the GitHub pull-request run. |
| `docker compose up`: MySQL + migrate + both apps healthy, `/orders` returns MySQL data, notify-svc logs each request | Passed |
| GitHub Actions workflows (actionlint) and scripts (shellcheck) | Passed |
| `scripts/deploy.sh` / `rollback.sh` logic against a fake AWS CLI: happy path, failed migration, circuit-breaker rollback, rollback to previous / chosen revision | Passed |
| `terraform fmt -check -recursive` | Passed |
| `terraform validate` | Passed: `Success! The configuration is valid.` (Terraform 1.13.5, hashicorp/aws 5.100.0) |
| Task settings the ECS task definitions use (read-only root filesystem, `/tmp` volume, non-root user, all capabilities dropped): both images start and answer `/health` with them under Docker | Passed |
| `terraform plan` (staging + production) | Passed: staging 81 to add, production 87 to add. Output in [docs/staging-plan.txt](docs/staging-plan.txt) and [docs/production-plan.txt](docs/production-plan.txt) (account ID redacted). Bootstrap: `validate` passes. |
| `infra/bootstrap` apply (state bucket, ECR, plan and push roles trusting the existing GitHub OIDC provider) | Applied |
| **pull-request** workflow on GitHub: lint, tests, Docker builds, Trivy, `terraform fmt`, `validate`, and `plan` for staging and production through OIDC | Passed (all jobs green) |
| `terraform apply` of staging/production, ECS deploy, ALB/HTTPS, CloudWatch delivery, deploy jobs on GitHub | **Not tested.** Needs real AWS spend and a domain. |

## Known limitations

- The app connects as the RDS **master user**. It should use a dedicated user with only the
  privileges it needs on the `orders` schema.
- **TLS to RDS** isn't enforced (`require_secure_transport`). That needs the RDS CA bundle in the image
  and `ssl` options in Django.
- Infrastructure changes are applied **manually** (`terraform apply`). The pipeline only plans.
- No autoscaling: task counts are fixed per environment.
- RDS-managed secret rotation: ECS injects the password when a task starts, so after a rotation the
  service needs a new deployment (`--force-new-deployment`) to pick up the new password.
- Both services are deployed together with the same SHA; a rollback also moves both back.

## Improvements with more time

- ECS Service Auto Scaling (target tracking on CPU or ALB requests per target).
- A dedicated MySQL application user created by a migration, plus TLS-only connections.
- A Terraform apply pipeline (plan artifact → approval → apply) with a separate, tightly scoped apply role.
- Image signing (cosign) and ECR scan results gating promotion. `tflint`/`checkov` for Terraform in CI.
- Blue/green deployments with CodeDeploy (or ECS native blue/green) and metric-based rollback.
- Container Insights, OpenTelemetry tracing, CloudWatch dashboards, and SLO-based alerting.
- VPC endpoints (ECR, S3, Logs, Secrets Manager) to cut NAT cost and keep traffic private.

## Before real production use

- Enforce TLS to RDS, use a least-privilege DB user, and enable Performance Insights and Enhanced Monitoring.
- Add AWS WAF on the ALB, enable ALB access logs (S3), VPC Flow Logs, CloudTrail and GuardDuty.
- Separate AWS accounts for staging and production (AWS Organizations), with SCPs.
- Make sure on-call alert routing (PagerDuty/Opsgenie) is configured, and test the restore runbook regularly.
- Add a scoped KMS CMK for the state bucket, enable state bucket access logging.
- Load-test to right-size task CPU/memory and counts.
- Pin all GitHub Actions to commit SHAs (only Trivy is pinned today).

## Tear down

```bash
# Per environment (production has deletion protection: set deletion_protection = false and apply first)
# TF_VAR_github_sub_prefix must be exported (see Step 0)
cd infra
terraform init -reconfigure -backend-config=environments/staging/backend.hcl -backend-config="bucket=<state bucket>"
terraform destroy -var-file=environments/staging/terraform.tfvars
# repeat for production, then (empty the ECR repos and the state bucket first):
terraform -chdir=bootstrap destroy
```
