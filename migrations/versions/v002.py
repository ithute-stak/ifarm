"""Narrow API commands and authenticated workspace projections."""

from pathlib import Path
from alembic import op

revision = "002"
down_revision = "001"


def upgrade():
    with op.get_bind().connection.driver_connection.cursor() as cursor:
        cursor.execute(
            (Path(__file__).resolve().parents[2] / "database/004_api.sql").read_text()
        )


def downgrade():
    raise RuntimeError("Use a forward correction or the pre-upgrade snapshot.")
