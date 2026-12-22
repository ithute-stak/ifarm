"""Nearby multi-offer checkout."""

from pathlib import Path
from alembic import op

revision = "020"
down_revision = "019"


def upgrade():
    with op.get_bind().connection.driver_connection.cursor() as cursor:
        cursor.execute(
            (
                Path(__file__).resolve().parents[2] / "database/022_nearby.sql"
            ).read_text()
        )


def downgrade():
    raise RuntimeError("Use a forward correction or the pre-upgrade snapshot.")
