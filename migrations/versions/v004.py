"""Private field maps, land evidence and seasonal operations."""

from pathlib import Path
from alembic import op

revision = "004"
down_revision = "003"


def upgrade():
    with op.get_bind().connection.driver_connection.cursor() as cursor:
        cursor.execute(
            (Path(__file__).resolve().parents[2] / "database/006_land.sql").read_text()
        )


def downgrade():
    raise RuntimeError("Use a forward correction or the pre-upgrade snapshot.")
