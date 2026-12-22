"""Weather forecasts and site alerts."""

from pathlib import Path
from alembic import op

revision = "014"
down_revision = "013"


def upgrade():
    with op.get_bind().connection.driver_connection.cursor() as cursor:
        cursor.execute(
            (
                Path(__file__).resolve().parents[2] / "database/016_weather.sql"
            ).read_text()
        )


def downgrade():
    raise RuntimeError("Use a forward correction or the pre-upgrade snapshot.")
