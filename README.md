# iFarm • Lesotho

A working local pilot for agricultural production and nearby trade, alongside the Research Information Tank (RIT) database design. **Use synthetic data only. No live payments, veterinary treatment or official animal transfers.**

## Start locally

Use Docker Compose v2 and Python 3. Run from the repository root on a new installation.

```sh
python3 scripts/configure.py
docker compose up --build -d
docker compose ps -a
docker compose run --rm --no-deps -e IFARM_DEMO=1 migrate python -m api.demo
```

Wait for migrate to exit successfully before generating passes. The last command creates a new simulated farm and buyer with eight-hour access passes. Treat them as private. Open http://localhost:3000 in two tabs and use one pass per tab. Open http://localhost:8000/docs to explore API schemas. Stop with `docker compose down`. This preserves the database. Do not regenerate .env for an existing volume.

1. The manager starts with 600 eggs at 30 eggs per tray. Log production or a loss and verify the stock balance.
2. Search as the buyer near Maputsoe at longitude 27.9, latitude −28.9. Reserve 15 trays at M60 each.
3. Refresh the manager view, confirm the order and mark collected after simulated handover. Verify M900 and five trays remaining if you started with 20. A receipt is a collection record only.
4. Add a maize forecast in kilograms. Check that it stays separate from available inventory.

## Repository guide

- [API routes and OpenAPI contract](docs/API.md)

- [Pilot scope and long-term roadmap](docs/ROADMAP.md)
- [Operating boundaries, backups and release gates](docs/OPERATIONS.md)
- [Database dictionary](database/tables.csv), [ER diagrams](database/diagrams), [SQL details](database/README.md) and [migrations](migrations)
- [FastAPI](api), [web](web), [mobile](mobile) and [tests](tests)
- [Local verification instructions](docs/TESTING.md)

This is an initial implementation. The schema covers later services whose APIs and screens are still pending. Local development access passes do not replace production authentication. No partner APIs, SMS, funds or live infrastructure are connected.
