"""Generate unique local credentials without overwriting existing settings."""

import os
import secrets

with os.fdopen(os.open(".env", os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "w") as f:
    for name in ("POSTGRES_PASSWORD", "APP_PASSWORD"):
        print(f"{name}={secrets.token_hex(32)}", file=f)
