"use client";
import { useState, FormEvent } from "react";
type Row = Record<string, string | number>;
type Data = {
  name: string;
  manager: boolean;
  sites: Row[];
  products: Row[];
  districts: string[];
  lots: Row[];
  orders: Row[];
  forecasts: Row[];
};
const cost = (v: unknown) => "M" + (Number(v) / 100).toFixed(2);
const id = () => crypto.randomUUID();
function field(label: string, name: string, value = "", type = "text") {
  return (
    <label>
      {label}
      <input
        name={name}
        type={type}
        defaultValue={value}
        step={type === "number" ? "any" : undefined}
        required
      />
    </label>
  );
}
export default function Home() {
  const [pass, key] = useState(""),
    [data, set] = useState<Data>(),
    [err, warn] = useState(""),
    [busy, lock] = useState(false);
  const [tab, go] = useState("Market"),
    [offers, show] = useState<Row[]>(),
    [packs, quantity] = useState(15);
  async function api(path: string, body?: object) {
    const r = await fetch("/service/v1/" + path, {
      method: body ? "POST" : "GET",
      headers: {
        Authorization: "Bearer " + pass.trim(),
        "Content-Type": "application/json",
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    if (!r.ok) {
      const j = await r.json().catch(() => null);
      throw Error(
        typeof j?.detail === "string"
          ? j.detail
          : "Check your entries or try again.",
      );
    }
    return r.json();
  }
  async function run(work: () => Promise<void>) {
    if (busy) return;
    lock(true);
    warn("");
    try {
      await work();
    } catch (e) {
      warn((e as Error).message);
    } finally {
      lock(false);
    }
  }
  async function refresh() {
    const w = await api("workspace");
    set(w);
    return w;
  }
  function submit(
    path: string,
    prepare: (v: Record<string, string>) => object,
  ) {
    return (e: FormEvent<HTMLFormElement>) => {
      e.preventDefault();
      const form = e.currentTarget;
      const v = Object.fromEntries(new FormData(form)) as Record<
        string,
        string
      >;
      run(async () => {
        await api(path, prepare(v));
        form.reset();
        await refresh();
        warn("Saved to your farm.");
      });
    };
  }
  const notice = <p role="status">{busy ? "Updating…" : err}</p>;
  const brand = (
    <strong className="logo">
      <i />
      iFarm
    </strong>
  );
  if (!data)
    return (
      <main className="entry">
        <article>
          {brand}
          <div className="land">
            <span>LESOTHO &nbsp; / &nbsp; LOCAL PILOT</span>
            <h1>
              From farm
              <br />
              to market.
            </h1>
          </div>
          <form
            onSubmit={(e) => {
              e.preventDefault();
              run(async () => {
                const w = await refresh();
                go(w.manager ? "Farm" : "Market");
              });
            }}
          >
            <h2>Open your workspace</h2>
            <label>
              Private demo pass
              <input
                type="password"
                required
                autoComplete="off"
                value={pass}
                onChange={(e) => key(e.target.value)}
              />
            </label>
            <button disabled={busy}>Continue</button>
            {notice}
            <small>
              Simulated stock and orders. Use the pass issued by your local
              demo.
            </small>
          </form>
        </article>
      </main>
    );
  const site = (
    <label>
      Farm
      <select name="site" required>
        {data.sites.map((s) => (
          <option key={s.id} value={s.id}>
            {s.name}
          </option>
        ))}
      </select>
    </label>
  );
  const products = (
    <label>
      Product
      <select name="product" defaultValue="EGG">
        {data.products.map((p) => (
          <option key={p.code} value={p.code}>
            {p.name} ({p.base_unit})
          </option>
        ))}
      </select>
    </label>
  );
  const open = data.orders.filter((x) =>
    ["held", "confirmed"].includes(String(x.state)),
  ).length;
  return (
    <main>
      <header>
        {brand}
        <nav>
          {(data.manager
            ? ["Farm", "Crops", "Market", "Orders"]
            : ["Market", "Orders"]
          ).map((x) => (
            <button
              key={x}
              className={tab === x ? "active" : ""}
              onClick={() => {
                go(x);
                warn("");
                show(undefined);
              }}
            >
              {x}
            </button>
          ))}
        </nav>
        <button onClick={() => location.reload()}>Sign out</button>
      </header>
      <section className="banner">
        <span>LESOTHO &nbsp; / &nbsp; DEMO WORKSPACE</span>
        <h1>{data.name}</h1>
        <div>
          {open} active orders{" "}
          {data.manager ? " · " + data.lots.length + " stock lots" : ""}
        </div>
      </section>
      <div className="bar">
        <h2>{tab}</h2>
        <button
          disabled={busy}
          onClick={() =>
            run(async () => {
              show(undefined);
              await refresh();
            })
          }
        >
          Refresh
        </button>
      </div>
      {notice}
      <fieldset disabled={busy}>
        {tab === "Farm" && (
          <>
            {data.lots.map((l) => (
              <article key={l.id}>
                <span>
                  {l.site} · {l.product}
                </span>
                <h2>{l.batch}</h2>
                <div className="stats">
                  <b>
                    {l.free} free ({l.unit})
                  </b>
                  <b>{l.reserved} reserved</b>
                  <b>{l.available_packs} packs offered</b>
                </div>
                <form
                  className="grid"
                  onSubmit={submit("lots/" + l.id + "/events", (v) => ({
                    ...v,
                    request_id: id(),
                    occurred: new Date().toISOString(),
                  }))}
                >
                  <label>
                    Movement
                    <select name="kind">
                      <option value="production">Production</option>
                      <option value="direct_sale">Direct sale</option>
                      <option value="loss">Loss</option>
                      <option value="use">Household use</option>
                    </select>
                  </label>
                  {field("Quantity in " + l.unit, "amount", "", "number")}
                  <button>Record</button>
                </form>
              </article>
            ))}
            <details>
              <summary>Register a farm</summary>
              <form className="grid" onSubmit={submit("farms", (v) => v)}>
                {field("Farm name", "name")}
                {field("Village", "village")}
                <label>
                  District
                  <select name="district">
                    {data.districts.map((d) => (
                      <option key={d}>{d}</option>
                    ))}
                  </select>
                </label>
                {field("Private longitude", "lon", "", "number")}
                {field("Private latitude", "lat", "", "number")}
                {field("Public pickup area", "pickup")}
                {field("Pickup longitude", "pickup_lon", "", "number")}
                {field("Pickup latitude", "pickup_lat", "", "number")}
                <button>Save farm</button>
              </form>
            </details>
            {data.sites.length > 0 && (
              <details>
                <summary>Add a stock lot</summary>
                <form
                  className="grid"
                  onSubmit={submit("lots", (v) => ({
                    ...v,
                    until: new Date(v.until).toISOString(),
                  }))}
                >
                  {site}
                  {products}
                  {field("Unique batch name", "batch")}
                  {field("Pack name", "pack", "tray")}
                  {field("Base units per pack", "size", "30", "number")}
                  {field("Price in lisente", "price_minor", "6000", "number")}
                  {field("Offer until (local)", "until", "", "datetime-local")}
                  <button>Create lot</button>
                </form>
              </details>
            )}
          </>
        )}
        {tab === "Crops" && (
          <>
            <article>
              <h3>Estimate a harvest</h3>
              <p>Forecasts stay separate from stock for sale.</p>
              <form className="grid" onSubmit={submit("forecasts", (v) => v)}>
                {site}
                {field("Field name", "field")}
                {field("Hectares", "hectares", "", "number")}
                <label>
                  Crop
                  <select name="product">
                    <option value="MAIZE">Maize (kg)</option>
                    <option value="CABBAGE">Cabbage (heads)</option>
                  </select>
                </label>
                {field("Variety", "variety")}
                {field("Quantity", "amount", "", "number")}
                {field("Planting date", "planted", "", "date")}
                {field("Harvest from", "start", "", "date")}
                {field("Harvest to", "end", "", "date")}
                <button>Save forecast</button>
              </form>
            </article>
            {data.forecasts.map((f) => (
              <article key={f.id}>
                <b>
                  {f.field} · {f.product} · {f.amount} {f.unit}
                </b>
                <p>
                  {f.start} – {f.end}
                </p>
              </article>
            ))}
          </>
        )}
        {tab === "Market" && (
          <>
            <article>
              <h3>Find nearby produce</h3>
              <form
                className="grid"
                onSubmit={(e) => {
                  e.preventDefault();
                  const v = Object.fromEntries(new FormData(e.currentTarget));
                  show(undefined);
                  run(async () => {
                    const result = await api("search", v);
                    quantity(Number(v.packs));
                    show(result);
                  });
                }}
              >
                {products}
                {field("Packs", "packs", "15", "number")}
                {field("Radius (metres)", "metres", "20000", "number")}
                {field("Longitude", "lon", "27.9", "number")}
                {field("Latitude", "lat", "-28.9", "number")}
                <button>Search nearby</button>
              </form>
            </article>
            {offers?.length === 0 && (
              <article>
                No matching packs. Try a wider radius or smaller quantity.
              </article>
            )}
            {offers?.map((a) => (
              <article key={a.offer_id}>
                <span>
                  {a.km} KM · {a.available_packs} AVAILABLE
                </span>
                <h2>{a.area}</h2>
                <p>
                  {cost(a.price_minor)} per {a.pack_name} of {a.pack_size} ·{" "}
                  {packs} packs for {cost(Number(a.price_minor) * packs)}
                </p>
                <button
                  onClick={() =>
                    run(async () => {
                      await api("holds", {
                        offer: a.offer_id,
                        packs,
                        price_minor: a.price_minor,
                        size: a.pack_size,
                        request_id: id(),
                        checkout: id(),
                      });
                      show(undefined);
                      await refresh();
                      go("Orders");
                    })
                  }
                >
                  Reserve {packs} packs
                </button>
              </article>
            ))}
          </>
        )}
        {tab === "Orders" && (
          <>
            {!data.orders.length && <article>No orders yet.</article>}
            {data.orders.map((o) => (
              <article key={o.id}>
                <span>
                  {o.side} · {o.state}
                </span>
                <h2>
                  {o.packs} packs · {o.product} · {cost(o.total_minor)}
                </h2>
                {o.state === "held" && (
                  <p>Hold ends {new Date(o.until).toLocaleString()}</p>
                )}
                <small>{o.id}</small>
                {o.side === "seller" && (
                  <div className="row">
                    {(o.state === "held"
                      ? ["confirmed", "cancelled"]
                      : o.state === "confirmed"
                        ? ["collected", "disputed", "cancelled"]
                        : []
                    ).map((a) => (
                      <button
                        key={a}
                        onClick={() => {
                          if (confirm("Mark this order " + a + "?"))
                            run(async () => {
                              await api("orders/" + o.id + "/" + a, {});
                              await refresh();
                            });
                        }}
                      >
                        Mark {a}
                      </button>
                    ))}
                  </div>
                )}
              </article>
            ))}
          </>
        )}
      </fieldset>
      <footer>
        iFarm & RIT · Training data only · No funds are transferred
      </footer>
    </main>
  );
}
