"use client";
import L from "leaflet";
import { useState, useRef, useEffect, FormEvent } from "react";
type Point = [number, number];
type Site = {
  name: string;
  id: string;
  village: string;
  district: string;
  lon: number;
  lat: number;
};
type Plot = {
  name: string;
  site: string;
  id: string;
  revision: number;
  hectares: number;
  estimated: boolean;
  geometry: { coordinates: Point[][][] } | null;
};
type Details = {
  entries: {
    kind: string;
    notes: string;
    day: string;
    ph: number | null;
    litres: number | null;
    id: string;
  }[];
  files: { id: string; caption: string }[];
};
type Props = {
  api: (path: string, body?: object) => Promise<any>;
  owner: boolean;
  refresh: () => Promise<unknown>;
};
const tiles = process.env.NEXT_PUBLIC_LAND_TILES;
const ll = ([x, y]: Point): Point => [y, x];
function MapPanel({
  site,
  points,
  setPoints,
  existing,
}: {
  site: Site;
  points: Point[];
  setPoints: React.Dispatch<React.SetStateAction<Point[]>>;
  existing: Point[];
}) {
  const container = useRef<HTMLDivElement>(null);
  const layer = useRef<L.LayerGroup | null>(null);
  const map = useRef<L.Map | null>(null);
  const [base, setBase] = useState(false);
  const [info, status] = useState("");
  useEffect(() => {
    const m = L.map(container.current!, {
      maxZoom: 21,
      minZoom: 6,
      doubleClickZoom: false,
    }).setView([site.lat, site.lon], 17);
    map.current = m;
    L.control.scale({ imperial: false }).addTo(m);
    L.circleMarker([site.lat, site.lon], {
      radius: 5,
      color: "#143924",
      fillOpacity: 1,
    })
      .bindTooltip("Private farm pin")
      .addTo(m);
    layer.current = L.layerGroup().addTo(m);
    if (existing.length > 2)
      m.fitBounds(existing.map(ll), { padding: [25, 25] });
    m.on("click", (e) =>
      setPoints((prev) =>
        prev.length < 500 ? [...prev, [e.latlng.lng, e.latlng.lat]] : prev,
      ),
    );
    return () => {
      m.remove();
      map.current = null;
    };
  }, [site.id]);
  useEffect(() => {
    if (!base || !tiles || !map.current) return;
    const source = L.tileLayer(tiles, {
      attribution:
        process.env.NEXT_PUBLIC_LAND_ATTRIBUTION || "Configured tiles",
      maxZoom: 21,
    }).addTo(map.current);
    return () => {
      source.remove();
    };
  }, [base]);
  useEffect(() => {
    const group = layer.current;
    if (!group) return;
    group.clearLayers();
    if (points.length >= 2)
      L.polygon(points.map(ll), {
        color: "#0b694d",
        fillOpacity: 0.26,
        interactive: false,
      }).addTo(group);
    points.forEach((p, i) =>
      L.circleMarker(ll(p), {
        radius: 5,
        color: "#0b694d",
        fillColor: "#f7ca68",
        fillOpacity: 1,
      })
        .bindTooltip(String(i + 1))
        .addTo(group),
    );
  }, [points]);
  function add(point: Point) {
    if (points.length >= 500) return;
    setPoints((p) => [...p, point]);
    map.current?.panTo(ll(point));
  }
  return (
    <>
      <div
        className="plotMap"
        ref={container}
        aria-label="Private boundary map"
      />
      <div className="row">
        <button
          type="button"
          onClick={() => setPoints((p) => p.slice(0, -1))}
          disabled={!points.length}
        >
          Undo point
        </button>
        <button type="button" onClick={() => setPoints([])}>
          Clear drawing
        </button>
        <button
          type="button"
          disabled={points.length >= 500}
          onClick={() => {
            if (!navigator.geolocation) {
              status("GPS requires a secure browser context.");
              return;
            }
            status("Locating…");
            navigator.geolocation.getCurrentPosition(
              ({ coords }) => {
                add([coords.longitude, coords.latitude]);
                status("GPS accuracy ±" + Math.round(coords.accuracy) + " m");
              },
              () => status("GPS unavailable. Enter coordinates below."),
              { enableHighAccuracy: true, timeout: 15000, maximumAge: 0 },
            );
          }}
        >
          Add GPS point
        </button>
      </div>
      <p>
        {points.length} points ·{" "}
        {info || "Tap the map, walk to a corner or enter coordinates."}
      </p>
      {tiles ? (
        <button type="button" onClick={() => setBase(!base)}>
          {base
            ? "Hide basemap"
            : "Load basemap · shares map area with provider"}
        </button>
      ) : (
        <small>
          Private coordinate grid. The dark pin marks the farm. No external
          imagery is loaded.
        </small>
      )}
      <form
        className="grid"
        onSubmit={(e) => {
          e.preventDefault();
          const v = new FormData(e.currentTarget);
          add([Number(v.get("lon")), Number(v.get("lat"))]);
          e.currentTarget.reset();
        }}
      >
        <label>
          Corner longitude
          <input
            type="number"
            min="-180"
            max="180"
            step="any"
            required
            name="lon"
          />
        </label>
        <label>
          Corner latitude
          <input
            type="number"
            min="-90"
            max="90"
            step="any"
            required
            name="lat"
          />
        </label>
        <button disabled={points.length >= 500}>Add corner</button>
      </form>
      {!!points.length && (
        <details>
          <summary>Inspect coordinates</summary>
          <ol>
            {points.map(([x, y], i) => (
              <li key={i}>
                {x.toFixed(6)}, {y.toFixed(6)}
              </li>
            ))}
          </ol>
        </details>
      )}
    </>
  );
}

export default function Land({ api, owner, refresh }: Props) {
  const [data, update] = useState<{ sites: Site[]; fields: Plot[] }>(),
    [siteId, pick] = useState(""),
    [fieldId, select] = useState("");
  const [points, setPoints] = useState<Point[]>([]),
    [details, history] = useState<Details>(),
    [kind, category] = useState("soil");
  const [notice, tell] = useState(""),
    [busy, setBusy] = useState(false);
  const site = data?.sites.find((s) => s.id === siteId);
  const plot = data?.fields.find((p) => p.id === fieldId);
  const path = "land/fields/" + fieldId;
  async function run(task: () => Promise<void>) {
    setBusy(true);
    tell("");
    try {
      await task();
    } catch (e) {
      tell((e as Error).message);
    } finally {
      setBusy(false);
    }
  }
  async function load() {
    const next = await api("land");
    update(next);
    return next;
  }
  useEffect(() => {
    run(async () => {
      const r = await load();
      pick(r.sites[0]?.id || "");
    });
  }, []);
  function choose(p?: Plot) {
    select(p?.id || "");
    setPoints(p?.geometry?.coordinates[0][0].slice(0, -1) || []);
    history(undefined);
    tell("");
    category("soil");
  }
  useEffect(() => {
    let live = true;
    if (fieldId)
      api(path)
        .then((d) => {
          if (live) history(d);
        })
        .catch((e) => {
          if (live) tell(e.message);
        });
    return () => {
      live = false;
    };
  }, [fieldId]);
  function record(e: FormEvent<HTMLFormElement>, target: string) {
    e.preventDefault();
    const form = e.currentTarget,
      v = Object.fromEntries(new FormData(form));
    run(async () => {
      if (target === "files") {
        const file = v.file as File;
        if (file.size > 1048576) throw Error("Choose a PDF up to 1 MiB.");
        const reader = new FileReader();
        const pdf = await new Promise<string>((ok, no) => {
          reader.onload = () => ok(String(reader.result).split(",")[1]);
          reader.onerror = () => no(Error("File unavailable"));
          reader.readAsDataURL(file);
        });
        await api(path + "/files", { caption: v.caption, pdf });
      } else await api(path + "/" + target, v);
      form.reset();
      category("soil");
      history(await api(path));
      await refresh();
      tell("Saved.");
    });
  }
  return (
    <fieldset disabled={busy}>
      {busy && <p>Updating land records…</p>}
      {notice && <p role="alert">{notice}</p>}
      {data && !site && (
        <article>
          Open Farm and register a farm to start drawing fields.
        </article>
      )}
      {site && data && (
        <>
          <article>
            <label>
              Farm site
              <select
                value={site.id}
                onChange={(e) => {
                  pick(e.target.value);
                  choose();
                }}
              >
                {data.sites.map((s) => (
                  <option key={s.id} value={s.id}>
                    {s.name} · {s.district}
                  </option>
                ))}
              </select>
            </label>
            <p>
              {site.village} · {site.lat.toFixed(5)}, {site.lon.toFixed(5)}
            </p>
            <div className="row">
              <button onClick={() => choose()}>New field</button>
              {data.fields
                .filter((f) => f.site === site.id)
                .map((f) => (
                  <button
                    key={f.id}
                    className={fieldId === f.id ? "chosen" : ""}
                    onClick={() => choose(f)}
                  >
                    {f.name} · {f.hectares} ha {f.estimated ? "(estimate)" : ""}
                  </button>
                ))}
            </div>
          </article>
          <article key={siteId + fieldId}>
            <h3>
              {plot
                ? plot.name + " · " + plot.hectares + " ha"
                : "Draw a field"}
            </h3>
            <p>
              Follow the edge in one direction. The last corner connects to the
              first. Save to calculate hectares. Use for planning only.
            </p>
            <MapPanel
              site={site}
              points={points}
              setPoints={setPoints}
              existing={plot?.geometry?.coordinates[0][0].slice(0, -1) || []}
            />
            <form
              className="grid"
              onSubmit={(e) => {
                e.preventDefault();
                const name = new FormData(e.currentTarget).get("name");
                run(async () => {
                  const result = await api("land/fields", {
                    site: siteId,
                    name,
                    points,
                    field: plot?.id,
                    revision: plot?.revision,
                  });
                  const updated = await load();
                  choose(updated.fields.find((f: Plot) => f.id === result.id));
                  await refresh();
                  tell("Boundary saved · " + result.hectares + " ha");
                });
              }}
            >
              <label>
                Field name
                <input
                  name="name"
                  defaultValue={plot?.name}
                  required
                  maxLength={100}
                />
              </label>
              <button disabled={points.length < 3}>
                {plot ? "Update boundary" : "Save boundary"}
              </button>
            </form>
          </article>
          {plot && (
            <section key={fieldId}>
              <article>
                <h3>Field journal</h3>
                <form
                  className="grid"
                  onSubmit={(e) => record(e, "activities")}
                >
                  <label>
                    Activity
                    <select
                      name="kind"
                      value={kind}
                      onChange={(e) => category(e.target.value)}
                    >
                      {[
                        "soil",
                        "irrigation",
                        "planting",
                        "harvest",
                        "inspection",
                        "other",
                      ].map((x) => (
                        <option key={x}>{x}</option>
                      ))}
                    </select>
                  </label>
                  <label>
                    Activity date
                    <input name="day" type="date" required />
                  </label>
                  {kind === "soil" && (
                    <label>
                      Soil pH
                      <input
                        type="number"
                        min="0"
                        max="14"
                        step="any"
                        name="ph"
                        required
                      />
                    </label>
                  )}
                  {kind === "irrigation" && (
                    <label>
                      Water (litres)
                      <input
                        type="number"
                        min="0.0001"
                        step="any"
                        name="litres"
                        required
                      />
                    </label>
                  )}
                  <label>
                    Notes
                    <input name="notes" required maxLength={500} />
                  </label>
                  <button>Save activity</button>
                </form>
                {details?.entries.map((r) => (
                  <div className="member" key={r.id}>
                    <b>
                      {r.day} · {r.kind}{" "}
                      {r.ph != null
                        ? "· pH " + r.ph
                        : r.litres != null
                          ? "· " + r.litres + " L"
                          : ""}
                    </b>
                    {r.notes}
                  </div>
                ))}
              </article>
              <details>
                <summary>Plan a crop on this field</summary>
                <form className="grid" onSubmit={(e) => record(e, "forecasts")}>
                  <label>
                    Crop
                    <select name="product">
                      <option value="MAIZE">Maize (kg)</option>
                      <option value="CABBAGE">Cabbage (heads)</option>
                    </select>
                  </label>
                  <label>
                    Variety
                    <input name="variety" required />
                  </label>
                  <label>
                    Expected quantity
                    <input type="number" step="any" name="amount" required />
                  </label>
                  {["planted", "start", "end"].map((x, i) => (
                    <label key={x}>
                      {["Planting date", "Harvest starts", "Harvest ends"][i]}
                      <input type="date" name={x} required />
                    </label>
                  ))}
                  <button>Add forecast</button>
                </form>
              </details>
              {owner && (
                <details>
                  <summary>Private land documents</summary>
                  <p>
                    Owner only. Use sample PDFs up to 1 MiB. Uploading a file
                    does not verify ownership.
                  </p>
                  <form className="grid" onSubmit={(e) => record(e, "files")}>
                    <label>
                      Document title
                      <input name="caption" required />
                    </label>
                    <label>
                      PDF
                      <input
                        name="file"
                        type="file"
                        accept="application/pdf"
                        required
                      />
                    </label>
                    <button>Store PDF</button>
                  </form>
                  {details?.files.map((f) => (
                    <div key={f.id} className="member">
                      {f.caption}
                      <button
                        onClick={() =>
                          run(async () => {
                            const file = await api(path + "/files/" + f.id);
                            const url = URL.createObjectURL(
                              new Blob(
                                [
                                  Uint8Array.from(atob(file.pdf), (c) =>
                                    c.charCodeAt(0),
                                  ),
                                ],
                                { type: "application/octet-stream" },
                              ),
                            );
                            const link = document.createElement("a");
                            link.href = url;
                            link.download = "field-" + f.id + ".pdf";
                            link.click();
                            setTimeout(() => URL.revokeObjectURL(url), 30000);
                          })
                        }
                      >
                        Download PDF
                      </button>
                    </div>
                  ))}
                </details>
              )}
            </section>
          )}
        </>
      )}
    </fieldset>
  );
}
