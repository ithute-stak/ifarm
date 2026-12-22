# Future private iFarm staging environment

**Deployment is on hold.** The owner will supply a new VPS. No hostname, public DNS, production host or production data is assigned. This repository change adds configuration only. A push or merge does not launch a server.

## Before the first deployment

- Confirm the new host and approval to use it. Select a reviewed commit. Verify Docker Compose supports the !reset and !override tags. Use an isolated checkout, a fresh database and fictional files.
- Generate fresh hexadecimal POSTGRES_PASSWORD and APP_PASSWORD values in a private .env.staging file outside version control. Do not reuse a developer .env or production credentials. Clear conflicting shell overrides.
- Use compose.yaml with compose.staging.yaml in that order. The project name is ifarm-staging. Confirm both volumes are new and project-specific. Do not run the base file alone.
- Keep the web listener on 127.0.0.1 port 3190. The database and API have no published ports. Use an authenticated private connection such as an SSH tunnel. Public exposure needs a separate access and TLS decision.
- Leave online forecasts and external map tiles disabled. Do not create shared static demo credentials.

## Configuration check only

The following command validates configuration and starts no containers. Avoid printing expanded secrets in build logs.

```sh
docker compose --env-file .env.staging -p ifarm-staging -f compose.yaml -f compose.staging.yaml config --quiet
```

The automated test in tests/test_staging.py uses disposable settings and checks the rendered port bindings, service dependencies and volume names. It skips when the Docker CLI is absent. Configuration validation does not establish that the future host can pull images, build or run the stack.

## Acceptance on the approved host

After a separately authorised launch, check that migrations complete at revision 029, the API reads the product table and the web health check reaches both the home page and /service/health. Confirm that only the local web listener is published. Verify the land upload directory is writable by the unprivileged API container.

Use separate owner, worker and buyer sessions. Record 93 eggs and three rejects. Verify 90 usable eggs and three offered trays after review. Repeat the 15-tray journey described in [Nearby pickups](NEARBY.md) with sufficient new stock. Check duplicate holds and rejection of restricted stock. Test mobile module search, worker isolation, PDF print and a sample file round trip. No real money, farm data or clinical records may be used.

If a check fails, stop the staging project and preserve the isolated logs and volumes. Review migration compatibility before reverting application code. Do not use volume deletion as a rollback. Record the tested commit, evidence and outstanding failures before inviting testers.

Staging overrides IFARM_ROAD_URL to an empty value. Keep external routing disabled during synthetic exercises. Review [pickup privacy](ROUTES.md) before enabling any location provider separately.
