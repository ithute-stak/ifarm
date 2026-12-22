"""Run as python -m scripts.contract from the project root. Does not open a connection."""
import json
import os
from pathlib import Path
os.environ.setdefault("DATABASE_URL", "postgresql+psycopg://localhost/ifarm")
from api.main import app

Path("docs/openapi.json").write_text(json.dumps(app.openapi(), sort_keys=True, indent=2) + "\n")
