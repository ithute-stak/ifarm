"use client";
import Notifications from "./notifications";
import Reviews, { Score, type Rating } from "./reviews";
import NearbyPlans, { type Pickup, type SplitSearch } from "./nearby";
import Navigation from "./navigation";
import Machinery from "./machinery";
import Workforce from "./workforce";
import Accounting from "./accounting";
import Planning from "./planning";
import MarketIntelligence from "./market-intelligence";
import Districts from "./districts";
import Learning from "./learning";
import Weather from "./weather";
import Finance from "./finance";
import Logistics from "./logistics";
import Cooperatives from "./cooperatives";
import Labs from "./labs";
import Insights from "./insights";
import Health from "./health";
import Livestock from "./livestock";
import Production from "./production";
import dynamic from "next/dynamic";
const PickupMap = dynamic(() => import("./pickup-map"), { ssr: false });
const Land = dynamic(() => import("./land"), { ssr: false });
import { useState, FormEvent } from "react";
import { Entry, Account, Recovery, type Profile } from "./accounts";
type Row = Record<string, string | number>;
type Offer = Row & { rating?: Rating | null };
type Data = {
  profile: Profile | null;
  name: string;
  manager: boolean;
  sites: Row[];
  products: Row[];
  districts: string[];
  lots: Row[];
  map_settings?: { id: string; site: string; area: string; lat: number; lon: number; visible: boolean; revision: number }[];
  orders: (Row & { pickup?: Pickup; destination?: { area: string; lat: number; lon: number } })[];
  forecasts: Row[];
};
const cost = (v: unknown) => "M" + (Number(v) / 100).toFixed(2);
const id = () => crypto.randomUUID();
const countLabel = (n: number, label: string) =>
  n + " " + label + (n === 1 ? "" : "s");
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
    [offers, setOffers] = useState<Offer[]>(),
    [split, setSplit] = useState<SplitSearch>(),
    [packs, quantity] = useState(15);
  const [landVersion, reloadLand] = useState(0);
  const [backup, setBackup] = useState("");
  function show(result: Offer[] | undefined) {
    setOffers(result);
    if (!result) setSplit(undefined);
  }
  function clearSession() {
    key("");
    set(undefined);
    show(undefined);
    go("Market");
    setBackup("");
  }
  function first(w: Data) {
    return w.manager || w.profile?.role === "worker" ? "Farm" : "Market";
  }
  async function api(path: string, body?: object, token = pass) {
    const r = await fetch("/service/v1/" + path, {
      method: body ? "POST" : "GET",
      headers: {
        ...(token ? { Authorization: "Bearer " + token.trim() } : {}),
        "Content-Type": "application/json",
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    if (!r.ok) {
      if (r.status === 401 && data && path !== "auth/password") clearSession();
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
  if (backup)
    return (
      <main className="entry">
        <article>
          {brand}
          <Recovery
            code={backup}
            done={() => {
              setBackup("");
              warn("");
            }}
          />
        </article>
      </main>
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
          <Entry
            busy={busy}
            notice={notice}
            submit={(mode, body) =>
              run(async () => {
                const result =
                  mode === "demo"
                    ? { token: body.pass }
                    : await api("auth/" + mode, body, "");
                if (result.recovery_code) setBackup(result.recovery_code);
                if (result.token) {
                  const w = await api("workspace", undefined, result.token);
                  key(result.token);
                  set(w);
                  go(first(w));
                }
              })
            }
          />
        </article>
      </main>
    );
  const worker = data.profile?.role === "worker";
  const tabs = data.manager
    ? ["Farm", "Production", "Land", "Crops", "Market", "Orders"]
    : worker
      ? ["Farm", "Production"]
      : ["Market", "Orders"];
  if (data.profile && !worker) tabs.push("Livestock");
  const care = data.profile && ["owner", "buyer"].includes(data.profile.role);
  if ((data.manager || worker) && data.profile) tabs.push("Weather");
  if (data.manager && data.profile)
    tabs.push("Production planner", "Insights", "Accounting", "Workforce", "Machinery");
  if (data.profile && !worker) tabs.push("Districts", "Market intelligence");
  if (care)
    tabs.push(
      "Cooperatives",
      "Logistics",
      "Finance",
      "Animal health",
      "Soil tests",
    );
  if (data.profile) tabs.push("Learn", "Account");
  tabs.unshift("Overview");
  function navigate(x: string) {
    if (!tabs.includes(x)) return;
    go(x);
    warn("");
    show(undefined);
    window.scrollTo(0, 0);
  }
  async function command(path: string, body: object) {
    let code: string | undefined;
    await run(async () => {
      const result = await api(path, body);
      if (result.recovery_code) {
        clearSession();
        setBackup(result.recovery_code);
        return;
      }
      code = result.code;
      if (path === "account/switch") {
        show(undefined);
        set(undefined);
        const w = await refresh();
        go(first(w));
      } else {
        await refresh();
        warn(
          path === "team/accept"
            ? "Joined. Select Switch workspace to open the farm."
            : "Changes saved.",
        );
      }
    });
    return code;
  }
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
    <main className="workspaceShell">
      <Navigation
        key={data.profile?.current ?? "demo"}
        tabs={tabs}
        current={tab}
        busy={busy}
        open={navigate}
      />
      <header>
        {brand}
        <div className="sessionTools">
          {data.profile && (
            <button
              disabled={busy}
              aria-current={tab === "Account" ? "page" : undefined}
              onClick={() => navigate("Account")}
            >
              Account
            </button>
          )}
          <button
            disabled={busy}
            onClick={() =>
              run(async () => {
                try {
                  await api("auth/logout", {});
                } finally {
                  clearSession();
                }
              })
            }
          >
            Sign out
          </button>
        </div>
      </header>
      <div className="workspaceBody">
        <section className="banner">
          <span>
            LESOTHO &nbsp; / &nbsp;{" "}
            {data.profile?.role.toUpperCase() || "DEMO WORKSPACE"}
          </span>
          <h1>{data.name}</h1>
          <div>
            {worker
              ? countLabel(data.lots.length, "assigned lot")
              : countLabel(open, "active order")}
            {data.manager
              ? " · " + countLabel(data.lots.length, "stock lot")
              : ""}
          </div>
          {tab !== "Overview" && (
            <button
              className="seeOverview"
              disabled={busy}
              onClick={() => navigate("Overview")}
            >
              View overview →
            </button>
          )}
        </section>
        <div className="bar">
          <h2>{tab}</h2>
          {data.profile && <Notifications key={data.profile.current + landVersion} api={api} disabled={busy}
            open={destination => run(async () => {
              await refresh();
              navigate(destination);
              reloadLand(i => i + 1);
            })} />}
          <button
            disabled={busy}
            onClick={() =>
              run(async () => {
                show(undefined);
                await refresh();
                reloadLand((i) => i + 1);
              })
            }
          >
            Refresh
          </button>
        </div>
        {notice}
        <fieldset disabled={busy}>
          {tab === "Overview" && (
            <>
              <div className="summaryCards">
                {(data.manager || worker) && (
                  <button onClick={() => navigate("Farm")}>
                    <span>Stock lots</span>
                    <strong>{data.lots.length}</strong>View inventory →
                  </button>
                )}
                {!worker && (
                  <button onClick={() => navigate("Orders")}>
                    <span>Active orders</span>
                    <strong>{open}</strong>Review orders →
                  </button>
                )}
                {data.manager && (
                  <button onClick={() => navigate("Crops")}>
                    <span>Crop forecasts</span>
                    <strong>{data.forecasts.length}</strong>View crop plans →
                  </button>
                )}
              </div>
              <article>
                <h3>What needs attention</h3>
                {data.manager && !data.sites.length && (
                  <p>Register your first farm to start recording production.</p>
                )}
                {open > 0 && !worker && (
                  <p>
                    {data.orders.filter((x) => x.state === "held").length} held
                    ·{" "}
                    {data.orders.filter((x) => x.state === "confirmed").length}{" "}
                    confirmed. Check collection dates in Orders.
                  </p>
                )}
                {!open && !worker && <p>No active orders.</p>}
                {worker && (
                  <p>Use Production for daily records at your assigned site.</p>
                )}
                {data.manager &&
                  data.lots.some((l) => l.production_status === "pending") && (
                    <p>
                      Review pending batches in Production before listing them.
                    </p>
                  )}
                <div className="row">
                  {data.manager && !data.sites.length && (
                    <button onClick={() => navigate("Farm")}>
                      Set up a farm
                    </button>
                  )}
                  {tabs.includes("Production") && (
                    <button onClick={() => navigate("Production")}>
                      Record output
                    </button>
                  )}
                  {tabs.includes("Market") && (
                    <button onClick={() => navigate("Market")}>
                      Find nearby produce
                    </button>
                  )}
                  {care && (
                    <button onClick={() => navigate("Cooperatives")}>
                      Combine farm offers
                    </button>
                  )}
                </div>
              </article>
              {data.lots.length > 0 && (
                <article>
                  <h3>Latest stock lots</h3>
                  {data.lots.slice(0, 5).map((l) => (
                    <div key={l.id} className="lotLine">
                      <b>
                        {l.product} · {l.batch}
                      </b>
                      <div>
                        {l.free} {l.unit} free · {l.reserved} reserved
                      </div>
                    </div>
                  ))}
                </article>
              )}
            </>
          )}
          {tab === "Finance" && care && data.profile && (
            <Finance api={api} key={data.profile.current + landVersion} />
          )}
          {tab === "Logistics" && care && data.profile && (
            <Logistics
              api={api}
              sites={data.sites}
              districts={data.districts}
              key={data.profile.current + landVersion}
            />
          )}
          {tab === "Cooperatives" && care && data.profile && (
            <Cooperatives
              api={api}
              refresh={refresh}
              key={data.profile.current + landVersion}
            />
          )}
          {tab === "Soil tests" && care && data.profile && (
            <Labs api={api} key={data.profile.current + landVersion} />
          )}
          {tab === "Learn" && data.profile && (
            <Learning
              api={api}
              locale={data.profile.locale}
              key={data.profile.current + landVersion}
            />
          )}
          {tab === "Weather" && (data.manager || worker) && data.profile && (
            <Weather api={api} key={data.profile.current + landVersion} />
          )}
          {tab === "Production planner" && data.manager && data.profile && (
            <Planning api={api} key={data.profile.current + landVersion} open={navigate} />
          )}
          {tab === "Market intelligence" && data.profile && !worker && (
            <MarketIntelligence api={api} key={data.profile.current + landVersion} survey={() => navigate("Districts")} />
          )}
          {tab === "Districts" && data.profile && !worker && (
            <Districts api={api} key={data.profile.current + landVersion} />
          )}
          {tab === "Machinery" && data.manager && data.profile && (
            <Machinery api={api} key={data.profile.current + landVersion} />
          )}
          {tab === "Workforce" && data.manager && data.profile && (
            <Workforce api={api} key={data.profile.current + landVersion} />
          )}
          {tab === "Accounting" && data.manager && data.profile && (
            <Accounting api={api} key={data.profile.current + landVersion} />
          )}
          {tab === "Insights" && data.manager && data.profile && (
            <Insights api={api} key={data.profile.current + landVersion} />
          )}
          {tab === "Account" && data.profile && (
            <Account
              key={data.profile.current}
              p={data.profile}
              sites={data.sites}
              command={command}
            />
          )}
          {tab === "Animal health" && care && data.profile && (
            <Health
              key={data.profile.current + landVersion}
              api={api}
              districts={data.districts}
            />
          )}
          {tab === "Livestock" && data.profile && !worker && (
            <Livestock
              key={data.profile.current + landVersion}
              api={api}
              role={data.profile.role}
            />
          )}
          {tab === "Production" && (data.manager || worker) && (
            <Production
              key={landVersion}
              api={api}
              refresh={refresh}
              manager={data.manager}
            />
          )}
          {tab === "Land" && data.manager && (
            <Land
              key={landVersion}
              api={api}
              refresh={refresh}
              owner={data.profile?.role === "owner"}
            />
          )}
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
                    {!worker && <b>{l.available_packs} packs offered</b>}
                  </div>
                  {!!l.production_status && (
                    <p>
                      Measured batch · {l.production_status}. Record new output
                      in Production.
                    </p>
                  )}
                  {(!worker || !l.production_status) && (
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
                        <select
                          name="kind"
                          required
                          defaultValue={l.production_status ? "" : "production"}
                        >
                          {l.production_status ? (
                            <option value="" disabled>
                              Choose a movement
                            </option>
                          ) : (
                            <option value="production">Production</option>
                          )}
                          {!worker && (
                            <>
                              {(!l.production_status ||
                                l.production_status === "released") && (
                                <option value="direct_sale">Direct sale</option>
                              )}
                              <option value="loss">Loss</option>
                              <option value="use">Household use</option>
                            </>
                          )}
                        </select>
                      </label>
                      {field("Quantity in " + l.unit, "amount", "", "number")}
                      <button>Record</button>
                    </form>
                  )}
                </article>
              ))}
              {worker && data.lots.length === 0 && (
                <article>No lots at your assigned site yet.</article>
              )}
              {!worker && (
                <>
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
                  {!!data.map_settings?.length && (
                    <details>
                      <summary>Pickup map privacy</summary>
                      <p>Only publish a safe meeting point. Buyers can see its exact coordinates before ordering. Hiding a point cannot recall copies already seen.</p>
                      {data.map_settings.map(p => (
                        <article key={p.id}>
                          <h3>{p.site} · {p.area}</h3>
                          <p>{p.lat}, {p.lon} · {p.visible ? "Published" : "Hidden"}</p>
                          <button onClick={() => {
                            if (!p.visible && !confirm("Publish these exact pickup coordinates to buyers?")) return;
                            run(async () => {
                              await api("pickups/visibility", { pickup: p.id, revision: p.revision, visible: !p.visible });
                              await refresh();
                            });
                          }}>{p.visible ? "Hide pickup pin" : "Publish pickup pin"}</button>
                        </article>
                      ))}
                    </details>
                  )}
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
                        {field(
                          "Price in lisente",
                          "price_minor",
                          "6000",
                          "number",
                        )}
                        {field(
                          "Offer until (local)",
                          "until",
                          "",
                          "datetime-local",
                        )}
                        <button>Create lot</button>
                      </form>
                    </details>
                  )}
                </>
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
                <p>Search single offers and matching packs across farms.</p>
                <form
                  onChange={() => show(undefined)}
                  className="grid"
                  onSubmit={(e) => {
                    e.preventDefault();
                    const v = Object.fromEntries(new FormData(e.currentTarget));
                    show(undefined);
                    run(async () => {
                      const [result, plans] = await Promise.all([
                        api("search", v),
                        api("nearby/plans", v),
                      ]);
                      quantity(Number(v.packs));
                      show(result);
                      setSplit({ query: v, plans, requestId: id() });
                    });
                  }}
                >
                  {products}
                  {field("Packs", "packs", "15", "number")}
                  {field("Radius (metres)", "metres", "20000", "number")}
                  {field("Longitude", "lon", "27.9", "number")}
                  {field("Latitude", "lat", "-28.9", "number")}
                  <button>Search nearby</button>
                  <button type="button" onClick={e => {
                    const form = e.currentTarget.form;
                    run(async () => {
                      if (!navigator.geolocation) throw Error("Location unavailable. Enter coordinates manually.");
                      const position = await new Promise<GeolocationPosition>((resolve, reject) =>
                        navigator.geolocation.getCurrentPosition(resolve, () => reject(Error("Location unavailable. Enter coordinates manually.")), { timeout: 10000 })
                      );
                      if (!form?.isConnected) return;
                      (form.elements.namedItem("lon") as HTMLInputElement).value = position.coords.longitude.toFixed(6);
                      (form.elements.namedItem("lat") as HTMLInputElement).value = position.coords.latitude.toFixed(6);
                      show(undefined);
                      warn("Check your coordinates before searching.");
                    });
                  }}>Use my location</button>
                </form>
              </article>
              {split && offers && <PickupMap key={split.requestId} search={split} offers={offers} api={api} />}
              {split && (
                <NearbyPlans
                  search={split}
                  reserve={(token) =>
                    run(async () => {
                      await api("nearby/reserve", {
                        ...split.query,
                        token,
                        request_id: split.requestId,
                      });
                      show(undefined);
                      go("Orders");
                      await refresh();
                      warn("Reserved together. Check each pickup and hold deadline.");
                    })
                  }
                />
              )}
              {offers?.length === 0 && !split?.plans.length && (
                <article>
                  No complete match. Try a wider radius or fewer packs.
                  {care && (
                    <>
                      <p>
                        Cooperatives can combine matching packs from several
                        farms. Check each pickup area and enter your quantity
                        again.
                      </p>
                      <button onClick={() => navigate("Cooperatives")}>
                        Check cooperative offers
                      </button>
                    </>
                  )}
                </article>
              )}
              {offers?.map((a) => (
                <article key={a.offer_id}>
                  <span>
                    {a.km} KM · {a.available_packs} AVAILABLE
                  </span>
                  <h2>{a.area}</h2>
                  <Score value={a.rating} />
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
              {(care || data.manager) && <Reviews key={String(data.profile?.current) + landVersion} api={api} />}
              {!data.orders.length && <article>No orders yet.</article>}
              {data.orders.map((o) => (
                <article key={o.id}>
                  <span>
                    {o.side} · {o.state}
                  </span>
                  <h2>
                    {o.packs} packs · {o.product} · {cost(o.total_minor)}
                  </h2>
                  {o.destination && (
                    <p><a target="_blank" rel="noopener noreferrer"
                      href={`https://www.google.com/maps/dir/?api=1&destination=${o.destination.lat},${o.destination.lon}&travelmode=driving`}>
                      Open {o.destination.area} in Google Maps
                    </a></p>
                  )}
                  {o.pickup && (
                    <p>
                      Pickup at {o.pickup.area} · {o.pickup.pack} of{" "}
                      {o.pickup.size} {o.pickup.unit}
                      <br />
                      <small>Combined checkout {o.pickup.checkout}</small>
                    </p>
                  )}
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
      </div>
    </main>
  );
}
