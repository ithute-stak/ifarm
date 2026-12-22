"""Clinic pharmacy, authorisations and livestock holds."""

from pathlib import Path
from alembic import op

revision = "008"
down_revision = "007"


def upgrade():
    with op.get_bind().connection.driver_connection.cursor() as cursor:
        cursor.execute(
            (
                Path(__file__).resolve().parents[2] / "database/010_pharmacy.sql"
            ).read_text()
        )


def downgrade():
    raise RuntimeError("Use a forward correction or the pre-upgrade snapshot.")
