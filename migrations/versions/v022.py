"""Private carrier quotations."""

from pathlib import Path
from alembic import op

revision = "022"
down_revision = "021"


def upgrade():
    with op.get_bind().connection.driver_connection.cursor() as cursor:
        cursor.execute(
            (
                Path(__file__).resolve().parents[2] / "database/024_freight.sql"
            ).read_text()
        )


def downgrade():
    raise RuntimeError("Use a forward correction or the pre-upgrade snapshot.")
