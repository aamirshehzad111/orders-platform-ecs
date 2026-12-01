# Architecture

## Diagram

![Architecture diagram](architecture.png)


```mermaid
flowchart LR
    user([Client]) -->|HTTPS 443 / HTTP 80 -> 301| alb

    subgraph AWS["AWS account - one VPC per environment (staging / production)"]
      subgraph public["Public subnets (2 AZs)"]
        alb["Application Load Balancer<br/>ACM certificate<br/>/orders -> TG orders-api<br/>/notify -> TG notify-svc"]
        nat["NAT gateway(s)"]
      end

      subgraph private["Private subnets (2 AZs)"]
        subgraph ecs["ECS cluster - Fargate"]
          orders["orders-api service<br/>(Django + gunicorn)<br/>tasks on port 8000, own SG"]
          notify["notify-svc service<br/>(Node.js)<br/>tasks on port 3000, own SG"]
        end
      end

      subgraph dbnet["Database subnets (2 AZs, no internet route)"]
        rds[("RDS MySQL 8.4<br/>encrypted, automated backups<br/>Multi-AZ in production")]
      end

      sm["Secrets Manager<br/>RDS-managed master secret"]
      cw["CloudWatch Logs + Alarms"]
      sns["SNS alerts topic"]
      ecr["ECR (shared, immutable tags)"]
    end

    alb -->|IP target group :8000| orders
    alb -->|IP target group :3000| notify
    orders -->|3306, SG: orders-api only| rds
    sm -. injected at task start by ECS .-> orders
    orders -- awslogs --> cw
    notify -- awslogs --> cw
    cw --> sns
    ecs -. pull images .-> ecr
    private -. egress .-> nat

    gha["GitHub Actions"] -->|OIDC, no static keys| ecr
    gha -->|OIDC, env-scoped role: new task definition revision, update service| ecs
```

## Request flow

1. The client resolves `app.example.com` (Route 53 alias) to the public ALB.
2. Port 80 always answers `301` to HTTPS. Port 443 terminates TLS with an ACM certificate.
3. Listener rules: `/orders` and `/orders/*` forward to the **orders-api** target group,
   `/notify` and `/notify/*` to the **notify-svc** target group. Anything else gets a fixed `404`.
4. Each target group contains the **IP addresses of the Fargate tasks** of that service. The ECS
   service registers new tasks and deregisters stopped ones automatically. The ALB health-checks
   every task on `/health`.
5. orders-api gets `DB_USER` / `DB_PASSWORD` as environment variables, injected by ECS from the
   RDS-managed secret when the task starts, and queries RDS MySQL in the database subnets.

## How a deployment works

1. The pipeline builds both images once and pushes them to ECR, tagged with the git SHA.
2. `scripts/deploy.sh` copies each service's current task definition, changes only the image tag,
   and registers it as a new **revision**.
3. It runs `python manage.py migrate` once as a one-off Fargate task with the new orders-api image.
4. It updates both services to the new revision. ECS starts new tasks, waits until the ALB reports
   them healthy, then drains and stops the old ones (minimum 100 % healthy, maximum 200 %).
5. If new tasks keep failing, the **deployment circuit breaker** returns the service to the previous
   revision automatically, and the pipeline job fails.

Terraform creates the services and the first task definition revision. After that, deployments only
add revisions; the ECS module always uses the newest one, so a later `terraform apply` doesn't undo a deploy.

## Security boundaries

| Layer | Control |
|---|---|
| Internet -> ALB | ALB SG allows only 80/443. HTTP redirects to HTTPS (TLS 1.2/1.3 policy). |
| ALB -> tasks | Each service has its own SG that allows only its container port, only from the ALB SG. |
| Tasks -> RDS | RDS SG allows 3306 only from the **orders-api** SG. notify-svc can't reach it. No public IP, no internet route. |
| Tasks -> AWS APIs | Per service: a **task execution role** (ECS pulls the image, writes logs, and for orders-api reads only the one DB secret) and a separate **task role** for the app code, with no permissions. |
| CI -> AWS | GitHub OIDC. Plan role is read-only; ECR push role works only from `main`; each environment's deploy role trusts only jobs running in that GitHub Environment and may only update that environment's two services and run its migration task. |
| Secrets | RDS generates and stores the master password in Secrets Manager; it never appears in Git, Terraform code, Terraform state, task definitions or images (the task definition only holds the secret's ARN). |
| Encryption | RDS storage (KMS), S3 state (SSE), SNS (KMS), ECR (AES-256), TLS at the ALB. |
