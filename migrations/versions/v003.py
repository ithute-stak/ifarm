"""Personal accounts, scoped team access and session lifecycle."""

from pathlib import Path
from alembic import op

revision = "003"
down_revision = "002"


def upgrade():
    with op.get_bind().connection.driver_connection.cursor() as cursor:
        cursor.execute(
            (
                Path(__file__).resolve().parents[2] / "database/005_identity.sql"
            ).read_text()
        )


def downgrade():
    raise RuntimeError("Use a forward correction or the pre-upgrade snapshot.")
