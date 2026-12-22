"""Animal passports, evidence and reviewed sales."""

from pathlib import Path
from alembic import op

revision = "006"
down_revision = "005"


def upgrade():
    with op.get_bind().connection.driver_connection.cursor() as cursor:
        cursor.execute(
            (
                Path(__file__).resolve().parents[2] / "database/008_passports.sql"
            ).read_text()
        )


def downgrade():
    raise RuntimeError("Use a forward correction or the pre-upgrade snapshot.")
