"""Production records, harvest batches and farm cash summaries."""

from pathlib import Path
from alembic import op

revision = "005"
down_revision = "004"


def upgrade():
    with op.get_bind().connection.driver_connection.cursor() as cursor:
        cursor.execute(
            (
                Path(__file__).resolve().parents[2] / "database/007_production.sql"
            ).read_text()
        )


def downgrade():
    raise RuntimeError("Use a forward correction or the pre-upgrade snapshot.")
