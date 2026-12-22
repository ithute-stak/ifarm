# Planning a collection

Use synthetic locations for this pilot.

1. As the owner, open **Farm → Pickup map privacy**. Verify the latitude and longitude of a safe public meeting point before publishing. All points start hidden. The map uses pickup coordinates, which could coincide with private land if you enter the same coordinates. Hiding removes the pin from future lookups. It cannot erase earlier views or copies.
2. In **Market**, enter the product, pack count, search radius and starting coordinates. **Use my location** asks the browser for permission and fills the fields. Check the values before searching. You can type coordinates if location access is unavailable.
3. Select **Search nearby → Show pickup map**. Blue indicates the start. Tap a numbered point for the offer details. Up to 100 eligible published offers may appear, including partial supplies. Area-only offers remain available through the normal search.
4. Choose a single offer or combined plan and select **Plan pickup route**. Every stop must be published. If supply or visibility changes, repeat the search. Planning holds no stock. A shared point counts as one stop. The planner visits the nearest remaining point by straight-line distance, which may give a longer drive than other sequences.
5. Check **Return to start** for a round trip. Dashed segments are straight lines and can cross rivers or mountains. Time uses distance divided by your sample speed and excludes loading. Verify actual road access before travelling.
6. Replace sample values with your consumption and local price. Fuel in litres equals km × litres per 100 km ÷ 100. Compare the fuel cost with a quote covering the same stops and return. For example, 20 km at 10 L/100 km and M20/L costs M40 in fuel. With M900 of eggs the total is M940, compared with M950 for an M50 hire. This comparison does not book transport.
7. Reserve through Market. Check each seller's confirmation under **Orders**. Opening the Google Maps link sends that published destination to Google. Refresh to check current permissions.

## Optional services

The default coordinate grid needs no external tiles. With NEXT_PUBLIC_LAND_TILES and NEXT_PUBLIC_LAND_ATTRIBUTION configured at build time, buyers can choose to load map tiles. Tile requests disclose the viewed area to the provider.

IFARM_ROAD_URL defaults to empty. Use only an approved HTTPS OSRM-compatible base URL. A buyer must explicitly opt in to send the starting point and ordered coordinates. The service receives coordinates in its URL, so review provider and proxy logging before enabling it. It estimates driving distance and duration for the chosen order. On failure retry without routing to get a labelled straight-line estimate. Automated checks simulate this service. No live provider is required.
