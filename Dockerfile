FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY api api
COPY migrations migrations
COPY alembic.ini .
COPY database database
COPY scripts scripts
USER 10001
CMD ["uvicorn","api.main:app","--host","0.0.0.0","--port","8000","--no-access-log"]
