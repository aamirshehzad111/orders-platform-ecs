"""Database credentials, read from environment variables at startup.

- Locally (docker compose) they come from the git-ignored .env file.
- On ECS, DB_USER and DB_PASSWORD are injected by ECS when the task starts, from the
  RDS-managed secret in AWS Secrets Manager (task definition "secrets"). The password
  is never in Terraform code, Terraform state, Git or the image.
"""

import os


def get_db_credentials():
    return os.getenv("DB_USER", "orders"), os.getenv("DB_PASSWORD", "")
