"""Install the SQL baseline without committing outside Alembic's transaction."""

from pathlib import Path
from alembic import op

revision = "001"
down_revision = None


def upgrade():
    root = Path(__file__).resolve().parents[2] / "database"
    cursor = op.get_bind().connection.driver_connection.cursor()
    with cursor:
        for filename in ("001_ifarm.sql", "002_runtime.sql"):
            sql = (root / filename).read_text()
            cursor.execute(sql.split("BEGIN;", 1)[1].rsplit("COMMIT;", 1)[0])
        cursor.execute("SET LOCAL search_path=public")


def downgrade():
    raise RuntimeError(
        "Baseline removal destroys farm data. Restore a verified snapshot."
    )
