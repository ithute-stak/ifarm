FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY api api
COPY migrations migrations
COPY alembic.ini .
COPY database database
COPY scripts scripts
RUN mkdir -p /app/private/land && chown -R 10001:10001 /app/private && chmod 700 /app/private/land
USER 10001
CMD ["uvicorn","api.main:app","--host","0.0.0.0","--port","8000","--no-access-log"]
