"use client";
import L from "leaflet";
import { useState, useEffect, useRef } from "react";
import type { SplitSearch } from "./nearby";

type Point = [number, number];
type Pin = { offer: string; area: string; lat: number; lon: number; pack: string;
  size: number; unit: string; available: number; price: number };
type Trip = { stops: Pin[][]; path: Point[]; metres: number; seconds: number | null;
  returning: boolean; roads: boolean };
type Results = { pins: Pin[]; road_enabled: boolean };
type Props = {
  search: SplitSearch;
  offers: Record<string, string | number>[];
  api: (path: string, body: object) => Promise<any>;
};
const tiles = process.env.NEXT_PUBLIC_LAND_TILES;
const money = (v: number) => "M" + v.toFixed(2);
const describe = (p: Pin) => p.area + " · " + p.available + " available · " +
  money(p.price / 100) + " per " + p.pack + " of " + p.size + " " + p.unit;

function Plot({ search, pins, trip }: { search: SplitSearch; pins: Pin[]; trip?: Trip }) {
  const node = useRef<HTMLDivElement>(null);
  const [background, setBackground] = useState(false);
  useEffect(() => {
    if (!node.current) return;
    const origin: Point = [Number(search.query.lat), Number(search.query.lon)];
    const map = L.map(node.current, { scrollWheelZoom: false, maxZoom: 19 });
    if (tiles && background) L.tileLayer(tiles, {
      attribution: process.env.NEXT_PUBLIC_LAND_ATTRIBUTION || "Configured tiles",
    }).addTo(map);
    L.control.scale({ imperial: false }).addTo(map);
    const bounds = L.latLngBounds([origin]);
    if (trip) {
      const line = L.polyline(trip.path, { color: "#215baf", dashArray: trip.roads ? undefined : "7 6" }).addTo(map);
      bounds.extend(line.getBounds());
    }
    const groups = new Map<string, Pin[]>();
    for (const p of pins) {
      const key = p.lat + "," + p.lon;
      if (!groups.has(key)) groups.set(key, []);
      groups.get(key)!.push(p);
    }
    function mark(point: Point, title: string, description: string, color: string) {
      bounds.extend(point);
      const detail = document.createElement("div");
      detail.textContent = description;
      L.circleMarker(point, { radius: 9, color: "white", fillColor: color, fillOpacity: 1 })
        .bindTooltip(title, { permanent: true, direction: "top", offset: [0,-6] })
        .bindPopup(detail).addTo(map);
    }
    mark(origin, "Start", "Search location", "#215baf");
    (trip?.stops ?? Array.from(groups.values())).forEach((group, i) =>
      mark([group[0].lat, group[0].lon], String(i+1), group.map(describe).join(" / "), "#126844"));
    map.fitBounds(bounds, { padding: [45, 45], maxZoom: 16 });
    const observer = new ResizeObserver(() => map.invalidateSize());
    observer.observe(node.current);
    return () => { observer.disconnect(); map.remove(); };
  }, [search, pins, trip, background]);
  return <>
    <div className="pickupPlot" ref={node} role="region" aria-label="Pickup locations" />
    {tiles && <label className="routeToggle"><input type="checkbox" checked={background}
      onChange={e => setBackground(e.target.checked)} />Load streets and share the viewed area with the tile provider</label>}
  </>;
}

function Costs({ trip, total }: { trip: Trip; total: number }) {
  const [speed, setSpeed] = useState("40");
  const [rate, setRate] = useState("10");
  const [price, setPrice] = useState("20");
  const [quote, setQuote] = useState("");
  const km = trip.metres / 1000;
  const minutes = trip.seconds === null ? km * 60 / Number(speed) : trip.seconds / 60;
  const litres = km * Number(rate) / 100;
  const fuel = Math.round(litres * Number(price) * 100) / 100;
  const valid = (v: string) => Number(v) > 0 && Number(v) <= 10000000;
  function field(label: string, value: string, set: (v: string) => void) {
    return <label>{label}<input type="number" min="0" step="any" value={value}
      onChange={e => set(e.target.value)} /></label>;
  }
  return <>
    <h3>{km.toFixed(2)} km · {trip.returning ? "Round trip" : "One way"}</h3>
    <p>{trip.roads ? "Road estimate" : "Straight lines only. Actual roads may be much longer."}
      {(trip.roads || valid(speed)) && Number.isFinite(minutes) && <> About {Math.ceil(minutes)} min excluding stops.</>}</p>
    <p>Replace the sample values with your own. Fuel excludes wear and driver costs.</p>
    <div className="grid">
      {!trip.roads && field("Average speed (km/h)", speed, setSpeed)}
      {field("Consumption (L/100 km)", rate, setRate)}
      {field("Fuel price (M/L)", price, setPrice)}
      {field("Transport quote (M, all in)", quote, setQuote)}
    </div>
    {valid(rate) && valid(price) ? <>
      <p>Fuel only · {litres.toFixed(2)} L · {money(fuel)}<br />Produce plus fuel · {money(total + fuel)}</p>
      {valid(quote) && <p>Produce plus hired transport · {money(total + Number(quote))}<br />
        Hire costs {money(Math.abs(Number(quote)-fuel))} {Number(quote) >= fuel ? "more" : "less"} than fuel alone.</p>}
    </> : <p>Enter a positive consumption and fuel price.</p>}
  </>;
}

export default function PickupMap({ search, offers, api }: Props) {
  const [result, setResult] = useState<Results>();
  const [trip, setTrip] = useState<Trip>();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [choice, setChoice] = useState(0);
  const [returning, setReturning] = useState(true);
  const [roads, setRoads] = useState(false);
  const packs = Number(search.query.packs);
  const options = [
    ...search.plans.map(p => ({
      label: p.strategy + " · " + p.pack + " × " + p.size + " " + p.unit + " · " + money(p.total/100),
      request: { token: p.token }, lines: p.lines,
    })),
    ...offers.filter(a => result?.pins.some(p => p.offer === a.offer_id && p.available >= packs)).map(a => ({
      label: a.area + " · " + a.pack_name + " × " + a.pack_size + " · " + money(Number(a.price_minor)*packs/100),
      request: { offer: a.offer_id }, lines: [{ offer: String(a.offer_id), packs }],
    })),
  ];
  const selected = options[choice];
  const quantity = (p: Pin) => selected.lines.find(l => l.offer === p.offer)?.packs ?? 0;
  async function load(route: boolean) {
    setBusy(true);
    setError("");
    setTrip(undefined);
    try {
      if (route) {
        setTrip(await api("nearby/trip", { ...search.query, ...selected.request, returning, roads, consent: roads }));
      } else {
        setChoice(0);
        setRoads(false);
        setResult(await api("nearby/map", search.query));
      }
    } catch (e) {
      setResult(undefined);
      setError(e instanceof Error ? e.message : "Try searching again.");
    } finally { setBusy(false); }
  }
  return <article className="pickupPlanner">
    <button disabled={busy} onClick={() => load(false)}>{result ? "Refresh pickup map" : "Show pickup map"}</button>
    {busy && <p role="status">Checking pickups…</p>}
    {error && <p role="alert">{error}</p>}
    {result && <>
      <p>Only published pickup points appear here. Private pickups can still be reserved below.</p>
      {!result.pins.length ? <p>No published points in range.</p> : <>
        <Plot search={search} pins={result.pins} trip={trip} />
        {!trip && <details><summary>{result.pins.length} mapped offers</summary>
          {result.pins.map(p => <p key={p.offer}>{describe(p)}</p>)}</details>}
        {selected && <fieldset disabled={busy}>
          <label>Pickup option<select value={choice} onChange={e => {
            setChoice(Number(e.target.value)); setTrip(undefined); setRoads(false);
          }}>{options.map((o,i) => <option key={i} value={i}>{o.label}</option>)}</select></label>
          <label className="routeToggle"><input type="checkbox" checked={returning}
            onChange={e => { setReturning(e.target.checked); setTrip(undefined); }} />Return to start</label>
          {result.road_enabled && <label className="routeToggle"><input type="checkbox" checked={roads}
            onChange={e => { setRoads(e.target.checked); setTrip(undefined); }} />Share my start and pickup coordinates with the road service to estimate driving distance</label>}
          <button onClick={() => load(true)}>Plan pickup route</button>
        </fieldset>}
        {trip && <>
          <h3>{trip.stops.length} pickup {trip.stops.length === 1 ? "stop" : "stops"}</h3>
          <p>Nearest remaining point first. Confirm each order before travelling.</p>
          <ol>{trip.stops.map((group,i) => <li key={i}>{group.map(p =>
            <div key={p.offer}>{p.area} · {quantity(p)} × {p.pack} · {money(quantity(p)*p.price/100)}</div>)}</li>)}</ol>
          <Costs trip={trip} total={trip.stops.flat().reduce((sum,p) => sum + quantity(p)*p.price,0)/100} />
        </>}
      </>}
    </>}
  </article>;
}
