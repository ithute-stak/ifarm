"""Farm cash reporting and monthly plans."""

from pathlib import Path
from alembic import op

revision = "017"
down_revision = "016"


def upgrade():
    with op.get_bind().connection.driver_connection.cursor() as cursor:
        cursor.execute(
            (
                Path(__file__).resolve().parents[2] / "database/019_accounting.sql"
            ).read_text()
        )


def downgrade():
    raise RuntimeError("Use a forward correction or the pre-upgrade snapshot.")
