import os

bind = f"0.0.0.0:{os.getenv('PORT', '8000')}"
workers = int(os.getenv("GUNICORN_WORKERS", "2"))
timeout = 30
# Give in-flight requests time to finish on SIGTERM (ECS / docker stop).
graceful_timeout = 20
accesslog = "-"
errorlog = "-"
access_log_format = '{"type":"access","method":"%(m)s","path":"%(U)s","status":%(s)s,"duration_ms":%(M)s}'
