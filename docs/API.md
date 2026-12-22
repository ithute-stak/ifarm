# API pilot / version 1

Use the interactive local reference at http://127.0.0.1:8000/docs. The static [OpenAPI contract](openapi.json) can also be imported by a client. Except for health and API documentation, use an Authorization bearer header with a short-lived demo pass. Do not place passes in URLs or logs.

| Request | User and result |
|---|---|
| GET /health | Database connectivity and product read check |
| GET /v1/workspace | Signed-in organisation, manager-only sites and balances, product catalogue, districts, recent orders |
| POST /v1/farms | Manager adds a farm, private site and separate pickup point atomically |
| POST /v1/lots | Manager publishes a zero-balance lot with price in lisente, pack units and cutoff |
| POST /v1/lots/{lot}/events | Manager submits a positive quantity and movement type. The API sets the sign |
| POST /v1/forecasts | Manager creates a new field, season and expected amount. This never increases stock |
| POST /v1/search | Nearby matches in approximate distance order. Longitude and latitude belong in the request body |
| POST /v1/holds | Buyer reserves a single offer for up to 15 minutes at the expected pack size and price |
| POST /v1/orders/{order}/{state} | Seller confirms, cancels, disputes or completes a pickup. Only legal transitions succeed |

## Example near Maputsoe

Send this body to POST /v1/search.

```json
{"product":"EGG","lon":27.9,"lat":-28.9,"metres":20000,"packs":15}
```

Read the offer ID, size and price from the selected result. A 30-egg pack priced at 6000 lisente costs M60. Submit the returned value as size, along with offer, price_minor, packs, a new request_id UUID and a checkout UUID. The database rechecks availability. The manager confirms the returned order ID, then records collection. The buyer refreshes workspace to see the result.

## Retries

For uncertain stock or hold submissions reuse the entire original payload, including request_id and timestamp or checkout. If receipt is uncertain in the browser, refresh first and inspect orders and stock. The pilot web interface does not persist an offline queue. Never send a new request key until the outcome is known. An invalid or expired pass returns 401. A denied operation can return 403. On 409 recheck stock, ownership or existing submissions. Correct invalid input on 422. If unavailable, preserve pending work and retry safely.
