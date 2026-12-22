"""Soil sample referrals and reviewed advice."""

from pathlib import Path
from alembic import op

revision = "010"
down_revision = "009"


def upgrade():
    with op.get_bind().connection.driver_connection.cursor() as cursor:
        cursor.execute(
            (
                Path(__file__).resolve().parents[2] / "database/012_labs.sql"
            ).read_text()
        )


def downgrade():
    raise RuntimeError("Use a forward correction or the pre-upgrade snapshot.")
