"""Personal in-app notifications."""

from pathlib import Path
from alembic import op

revision = "027"
down_revision = "026"


def upgrade():
    with op.get_bind().connection.driver_connection.cursor() as cursor:
        cursor.execute(
            (
                Path(__file__).resolve().parents[2] / "database/029_notifications.sql"
            ).read_text()
        )


def downgrade():
    raise RuntimeError("Use a forward correction or the pre-upgrade snapshot.")
