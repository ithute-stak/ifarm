import os
import psycopg
from psycopg import sql
from alembic import command
from alembic.config import Config

command.upgrade(Config("alembic.ini"), "head")
with psycopg.connect(
    os.environ["MIGRATION_URL"].replace("postgresql+psycopg:", "postgresql:")
) as conn:
    if not conn.execute("SELECT FROM pg_roles WHERE rolname='ifarm_api'").fetchone():
        conn.execute(
            sql.SQL(
                "CREATE ROLE ifarm_api LOGIN NOSUPERUSER NOBYPASSRLS PASSWORD {}"
            ).format(sql.Literal(os.environ["APP_PASSWORD"]))
        )
        conn.execute("GRANT ifarm_runtime TO ifarm_api")
