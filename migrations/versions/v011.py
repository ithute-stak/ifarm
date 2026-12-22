"""Cooperatives and multi-farm reservations."""

from pathlib import Path
from alembic import op

revision = "011"
down_revision = "010"


def upgrade():
    with op.get_bind().connection.driver_connection.cursor() as cursor:
        cursor.execute(
            (
                Path(__file__).resolve().parents[2] / "database/013_cooperatives.sql"
            ).read_text()
        )


def downgrade():
    raise RuntimeError("Use a forward correction or the pre-upgrade snapshot.")
