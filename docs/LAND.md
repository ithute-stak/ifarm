# Phase 3 · Farm and field pilot

Use synthetic locations and sample documents only. The first release is for the web workspace and API. No private location is returned in the public offer search.

## Walk through a field

1. Sign in as a farmer. Under Farm, register each site with a private farm point and a separate public meeting point. Each registration creates a farm and its first site. Under Account, assign managers across the workspace or workers to one site using Phase 2 invitations.
2. Open Land and select the site. Click the map around the perimeter in order, enter longitude followed by latitude, or use Add GPS point at each corner on a device with location permission. GPS needs a secure context. Pay attention to the accuracy reading. Undo removes the last point. Clear drawing changes only the draft.
3. Give the field a name and save. Review the calculated area. Reopen a field to redraw it or map a previously estimated field. A conflicting edit returns 409. Refresh and reapply the intended changes. Changing tabs or refreshing discards unsaved drawing.
4. Use Field journal to record soil pH, litres of irrigation water, planting, inspections, harvest observations and other activities. Journal notes do not change inventory. Use Plan a crop on this field for maize or cabbage. This links a new season and forecast to the existing parcel. Crops still supports an estimated new field without drawing.
5. Only a registered owner can attach and retrieve sample PDFs. Managers see field locations and activities but no ownership files. Buyers and site workers have no land access. Staff still use Farm to log production against eligible assigned lots.

## Measurements and maps

The API accepts a single outer ring of 3–500 points in WGS84 longitude/latitude order. It closes the ring, checks validity and distance from the site pin, computes spheroidal area with PostGIS and stores a MultiPolygon. The 50 km site radius is a pilot safeguard against misplaced coordinates. Area is rounded to four decimals in hectares. No holes, split parcels, boundary adjudication or legal survey certification. Multiple fields may overlap. Do not treat the total as verified land ownership.

The default map uses a plain local background with zoom, scale, private pin and boundary overlays. No aerial imagery or third-party tile calls by default. For optional background maps, configure NEXT_PUBLIC_LAND_TILES (an HTTPS XYZ template with {z}, {x} and {y}) and NEXT_PUBLIC_LAND_ATTRIBUTION before building web. Respect provider licence and attribution. Only use a trusted, approved endpoint. The user must opt in to load tiles. Tile coordinates reveal the approximate area. Do not put secret keys in these public variables.

## Data and release controls

Apply Alembic revision 004 on top of 003. The field table stores the current boundary, revision and area. The audit records identify edits but do not archive every previous polygon. Land entries are chronological observations. Formal laboratory reports and professional recommendations remain separate.

The API stores evidence metadata and a SHA-256 checksum in PostgreSQL. The file itself is stored with a generated UUID under IFARM_FILES or private/land in the API working directory. Compose persists /app/private in the land_files volume. Back up both files and database together. Limit uploads to 1 MiB and set HTTP body limits at the reverse proxy. The service checks the PDF envelope and verifies checksums on read. It does not validate title, scan for malware or certify PDF contents. A failed database commit after writing a file can leave an orphan. Before real uploads add quarantine, malware scanning, retention controls, orphan reconciliation, encryption and independent access logging.

## API

| Method and route | Scope |
|---|---|
| GET /v1/land | Manager or owner sites, area, boundaries and revisions |
| POST /v1/land/fields | Create or edit with field ID and expected revision |
| GET /v1/land/fields/{field} | Journal and owner-only document list |
| POST /v1/land/fields/{field}/activities | Record dated field activity |
| POST /v1/land/fields/{field}/forecasts | Plan a crop on the existing field |
| POST /v1/land/fields/{field}/files | Store a caption and base64 PDF as owner |
| GET /v1/land/fields/{field}/files/{file_id} | Retrieve the checked file as owner |
