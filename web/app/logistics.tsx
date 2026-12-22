"use client";
import { Score, type Rating } from "./reviews";
import { CaseFile } from "./disputes";
import { DeliveryPayment, MyShares, type Demo } from "./delivery-payment";
import { FormEvent, useEffect, useState, useRef } from "react";
type Slot = { start: string; end: string };
type Resource = {
  rating?: Rating | null;
  id: string;
  name: string;
  kind: string;
  price: number;
  district: string;
  capacity: number | null;
  mine: boolean;
  busy: Slot[];
};
type Load = { id: string; pickup: string; packs: number; product: string };
type Stop = {
  pickup: string; product: string; packs: number; state: string;
  sale: string | null; collected_at: string | null;
};

function Itinerary({ stops, cancelled }: { stops: Stop[]; cancelled?: boolean }) {
  const done = stops.filter(s => s.collected_at).length;
  return <section className="tripStops">
    <strong>{done} of {stops.length} pickups confirmed</strong>
    <ol>{stops.map((s,i) => <li key={i}>
      <b>{s.pickup}</b> · {s.product} · {s.packs} packs
      {s.sale && <small>Order {s.sale}</small>}
      <small>{s.collected_at ? "Collected " + stamp(s.collected_at) :
        s.state === "confirmed" ? (cancelled ? "Not collected on this trip" : "Awaiting handover") : s.state}</small>
    </li>)}</ol>
  </section>;
}

function Receipt({ job }: { job: Job }) {
  if (!job.stops || !job.finished || job.state !== "completed") return null;
  const lines = [
    "iFarm | Combined delivery receipt", "Tracking " + job.reference,
    "Vehicle " + job.name, "Destination " + job.destination,
    ...job.stops.flatMap((s,i) => [
      "", (i+1) + ". " + s.pickup + " | " + s.product + " | " + s.packs + " packs",
      ...(s.sale ? ["Order " + s.sale] : []), "Collected " + s.collected_at,
    ]),
    "", "Total packs " + job.packs, "Agreed transport " + money(job.quote),
    "Dispatched " + job.started, "Delivery confirmed " + job.finished,
    "Proof of delivery only. Payment status is outside this pilot.",
  ];
  return <a download={job.reference + ".txt"}
    href={"data:text/plain;charset=utf-8," + encodeURIComponent(lines.join("\n"))}>
    Download combined delivery receipt
  </a>;
}

type Job = Slot & {
  stops?: Stop[];
  id: string;
  provider: boolean;
  name: string;
  kind: string;
  state: string;
  quote: number;
  pickup: string | null;
  packs: number | null;
  product: string | null;
  destination: string | null;
  sale: string | null;
  collected: boolean;
  reference: string | null;
  started: string | null;
  finished: string | null;
};
type Book = { demo: Demo; calls: FreightCall[]; resources: Resource[]; sales: Load[]; bookings: Job[] };
type Save = (body: object, form?: HTMLFormElement) => Promise<void>;
const money = (n: number) => "M" + (n / 100).toFixed(2);
const stamp = (v: string) => new Date(v).toLocaleString();
type Bid = {
  rating?: Rating | null;
  id: string;
  vehicle: string;
  capacity: number;
  amount: number | null;
  unavailable: boolean;
};
type FreightCall = Slot & {
  stops?: Stop[];
  id: string;
  sale: string | null;
  district: string;
  pickup: string;
  product: string;
  packs: number;
  bids: Bid[];
};

function Freight({ book, districts, save }: { book: Book; districts: string[]; save: Save }) {
  const [selected, choose] = useState("");
  const [additional, setAdditional] = useState<string[]>([]);
  const orders = book.sales.filter(s => !book.calls.some(c =>
    c.sale === s.id || c.stops?.some(stop => stop.sale === s.id)
  ));
  const order = orders.find(s => s.id === selected);
  const route = [order, ...additional.map(id => orders.find(s => s.id === id))]
    .filter((s): s is Load => !!s);
  const total = route.reduce((sum,s) => sum + s.packs,0);
  const vehicles = book.resources.filter(r =>
    !r.mine && r.kind === "vehicle" && order && (r.capacity ?? 0) >= total
  );
  function invite(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const form = e.currentTarget;
    const data = new FormData(form);
    const vehicles = data.getAll("vehicles");
    if (!vehicles.length || vehicles.length > 20) {
      alert("Choose between 1 and 20 vehicles.");
      return;
    }
    void save({
      action: "invite", sale: selected, additional_sales: route.slice(1).map(s => s.id), vehicles, district: data.get("district"),
      start: new Date(String(data.get("start"))).toISOString(),
      end: new Date(String(data.get("end"))).toISOString(),
    }, form).then(() => { choose(""); setAdditional([]); });
  }
  return <>
    <article>
      <h3>Delivery quotes</h3>
      {orders.length ? <details>
        <summary>Compare carrier prices</summary>
        <p>Select the first order, then add pickups in travel order. Invite up to 20 vehicles for one all-in quote each. Only invited providers see the pickup area, product, packs, delivery district and time window. Check weight and load suitability separately.</p>
        <form onSubmit={invite}>
          <div className="grid">
            <label>Order for quotes
              <select required value={order?.id ?? ""} onChange={e => { choose(e.target.value); setAdditional([]); }}>
                <option value="">Choose order</option>
                {orders.map(s => <option key={s.id} value={s.id}>
                  {s.pickup} · {s.packs} packs · {s.product} · {s.id.slice(0,8)}
                </option>)}
              </select>
            </label>
            <label>Destination district
              <select required name="district" defaultValue="">
                <option value="">Choose district</option>
                {districts.map(d => <option key={d}>{d}</option>)}
              </select>
            </label>
            <label>Collection from<input type="datetime-local" required name="start" /></label>
            <label>Delivery by<input type="datetime-local" required name="end" /></label>
          </div>
          {order && orders.length > 1 && <section className="tripStops">
            <h3>Pickup sequence · {total} packs</h3>
            <ol>{route.map((s,i) => <li key={s.id}>
              {s.pickup} · {s.product} · {s.packs} packs
              {i > 0 && <button type="button" onClick={() =>
                setAdditional(additional.filter(id => id !== s.id))}>Remove {s.pickup}</button>}
            </li>)}</ol>
            {route.length < 20 && orders.filter(s => !route.includes(s)).map(s =>
              <button key={s.id} type="button" onClick={() => setAdditional([...additional,s.id])}>
                Add {s.pickup} · {s.packs} packs · {s.product} · {s.id.slice(0,8)}
              </button>)}
          </section>}
          {order && <fieldset key={route.map(s => s.id).join(",")}>
            <legend>Vehicles with enough pack capacity</legend>
            {!vehicles.length && <p>No suitable listings yet.</p>}
            {vehicles.map(r => <label key={r.id} className="carrierChoice">
              <input type="checkbox" name="vehicles" value={r.id} />
              {r.name} · {r.district} · {r.capacity} packs · {r.id.slice(0,8)}
            </label>)}
            {!!vehicles.length && <button>Request fixed quotes</button>}
          </fieldset>}
        </form>
      </details> : <p>New requests need a confirmed order with no open request or transport booking.</p>}
      <small>Quotes expire at collection time. Refresh logistics to see replies. A direct booking closes the quote request.</small>
    </article>
    {book.calls.map(c => <article key={c.id}>
      <span>{c.sale ? "Compare offers · " + c.sale.slice(0,8) : "Carrier invitation"}</span>
      <h3>{c.stops ? c.stops.length + " pickups" : c.pickup} → {c.district}</h3>
      {c.stops && <Itinerary stops={c.stops} />}
      <p>{c.stops ? "Combined load" : c.product} · {c.packs} packs<br />{stamp(c.start)} – {stamp(c.end)}</p>
      {c.bids.map(b => <div key={b.id} className="freightBid">
        <strong>{b.vehicle} · {b.capacity} packs · {b.id.slice(0,8)}</strong>
        {c.sale && <Score carrier value={b.rating} />}
        <p>{b.unavailable ? "Unavailable" : b.amount === null ? "Awaiting price" : money(b.amount) + " all in"}</p>
        {!b.unavailable && (c.sale ? b.amount !== null && (
          <button onClick={() => {
            if (confirm("Book " + b.vehicle + " for " + money(b.amount!) + " and close all other offers?"))
              void save({action:"award", bid:b.id, amount:b.amount});
          }}>Book for {money(b.amount)}</button>
        ) : <>
          {b.amount === null && <form onSubmit={e => {
            e.preventDefault();
            const form = e.currentTarget;
            const amount = Math.round(Number(new FormData(form).get("price")) * 100);
            void save({action:"bid", bid:b.id, amount}, form);
          }}>
            <label>All-in delivery price (M)
              <input type="number" name="price" min="0.01" max="10000000" step="0.01" required />
            </label>
            <p>The buyer can book at this price without further approval.</p>
            <button>Submit fixed quote</button>
          </form>}
          <button onClick={() => {
            if (confirm("Withdraw from this delivery?")) void save({action:"withdraw_bid", bid:b.id});
          }}>{b.amount === null ? "Decline invitation" : "Withdraw quote"}</button>
        </>)}
      </div>)}
      {c.sale && <button onClick={() => {
        if (confirm("Close this request without booking?")) void save({action:"close_call", call:c.id});
      }}>Close quote request</button>}
    </article>)}
  </>;
}

function Listing({
  r,
  sales,
  districts,
  save,
}: {
  r: Resource;
  sales: Load[];
  districts: string[];
  save: Save;
}) {
  const [start, from] = useState(""),
    [end, to] = useState("");
  const vehicle = r.kind === "vehicle";
  const hours = Math.ceil((Date.parse(end) - Date.parse(start)) / 3600000);
  const eligible = sales.filter((s) => s.packs <= (r.capacity ?? 0));
  function book(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const form = e.currentTarget;
    void save(
      {
        action: "book",
        resource: r.id,
        price: r.price,
        start: new Date(start).toISOString(),
        end: new Date(end).toISOString(),
        ...Object.fromEntries(new FormData(form)),
      },
      form,
    );
  }
  return (
    <article>
      <span>
        {r.mine ? "My listing · " : ""}
        {r.kind} · {r.district}
      </span>
      <h3>{r.name}</h3>
      {vehicle && <Score carrier value={r.rating} />}
      <p>
        {money(r.price)} per started hour{" "}
        {vehicle && " · Up to " + r.capacity + " packs"}
      </p>
      {!!r.busy.length && (
        <details>
          <summary>Reserved times ({r.busy.length})</summary>
          {r.busy.map((t) => (
            <p key={t.start}>
              {stamp(t.start)} – {stamp(t.end)}
            </p>
          ))}
        </details>
      )}
      {r.mine ? (
        <button onClick={() => save({ action: "unlist", resource: r.id })}>
          Remove listing
        </button>
      ) : vehicle && !eligible.length ? (
        <small>
          You need a confirmed order within the pack limit and without a
          transport booking.
        </small>
      ) : (
        <details>
          <summary>Request {vehicle ? "transport" : "equipment"}</summary>
          <form onSubmit={book}>
            {vehicle && (
              <>
                <p>
                  Share the pickup area, product, pack count and destination
                  district with this carrier. Check load suitability separately.
                </p>
                <div className="grid">
                  <label>
                    Confirmed order
                    <select required name="sale" defaultValue="">
                      <option value="">Select order</option>
                      {eligible.map((s) => (
                        <option key={s.id} value={s.id}>
                          {s.product} · {s.packs} packs · {s.pickup} ·{" "}
                          {s.id.slice(0, 8)}
                        </option>
                      ))}
                    </select>
                  </label>
                  <label>
                    Delivery district
                    <select required name="district" defaultValue="">
                      <option value="">Choose district</option>
                      {districts.map((d) => (
                        <option key={d}>{d}</option>
                      ))}
                    </select>
                  </label>
                </div>
              </>
            )}
            <div className="grid">
              <label>
                Start time
                <input
                  type="datetime-local"
                  required
                  value={start}
                  onChange={(e) => from(e.target.value)}
                />
              </label>
              <label>
                End time
                <input
                  type="datetime-local"
                  required
                  value={end}
                  onChange={(e) => to(e.target.value)}
                />
              </label>
            </div>
            {hours > 0 && hours <= 720 ? (
              <p>
                Estimated charge · {hours} h · {money(hours * r.price)}
              </p>
            ) : (
              <small>Choose a future window of up to 30 days.</small>
            )}
            <button disabled={!(hours > 0 && hours <= 720)}>
              Send booking request
            </button>
          </form>
        </details>
      )}
    </article>
  );
}
function Booking({ j, save, demo }: { j: Job; save: Save; demo: Demo }) {
  const vehicle = j.kind === "vehicle";
  const act = (action: string) => save({ action, booking: j.id });
  const state =
    j.state === "active"
      ? vehicle
        ? "In transit"
        : "On hire"
      : j.state === "returning"
        ? "Return reported"
        : j.state;
  return (
    <article>
      <span>
        {j.provider ? "Providing" : "Hiring"} · {state}
      </span>
      <h3>
        {j.name} · {money(j.quote)}
      </h3>
      <p>
        {stamp(j.start)} – {stamp(j.end)}
      </p>
      {j.stops && <>
        <p>{j.packs} packs → {j.destination}</p>
        <Itinerary stops={j.stops} cancelled={j.state === "cancelled"} />
        {j.state === "cancelled" && j.stops.some(s => s.collected_at) &&
          <p>Trip cancelled after a handover. Coordinate the collected goods directly with the other party.</p>}
        <Receipt job={j} />
      </>}
      {vehicle && !j.stops && (
        <p>
          {j.product} · {j.packs} packs · {j.pickup} → {j.destination}
        </p>
      )}
      {j.sale && !j.stops && <small>Order {j.sale}</small>}
      {j.reference && <small>Tracking reference {j.reference}</small>}
      <DeliveryPayment demo={demo} booking={j} save={save} />
      {j.started && (
        <small>
          {vehicle ? "Dispatched" : "Issued"} {stamp(j.started)}
        </small>
      )}
      {j.finished && (
        <small>
          {vehicle ? "Delivery confirmed" : "Return confirmed"}{" "}
          {stamp(j.finished)}
        </small>
      )}
      {j.state === "accepted" && (
        <small>
          {vehicle && !j.collected
            ? "Waiting for seller collection in Orders."
            : "Provider can start during the reserved window."}
        </small>
      )}
      <div className="row">
        {j.provider && j.state === "requested" && (
          <button onClick={() => act("accept")}>Accept booking</button>
        )}
        {["requested", "accepted"].includes(j.state) && (
          <button
            onClick={() => {
              if (confirm("Cancel this booking?")) void act("cancel");
            }}
          >
            Cancel booking
          </button>
        )}
        {j.provider && j.state === "accepted" && (!vehicle || j.collected) && (
          <button onClick={() => act("start")}>
            {vehicle ? "Dispatch order" : "Issue equipment"}
          </button>
        )}
        {!j.provider && j.state === "active" && (
          <button onClick={() => act(vehicle ? "finish" : "return")}>
            {vehicle ? "Confirm delivery" : "Report return"}
          </button>
        )}
        {j.provider && j.state === "returning" && (
          <button onClick={() => act("finish")}>Confirm return</button>
        )}
      </div>
    </article>
  );
}
export default function Logistics({
  api,
  sites,
  districts,
}: {
  api: (path: string, body?: object) => Promise<Book | { id: string } | { photo: string }>;
  sites: Record<string, string | number>[];
  districts: string[];
}) {
  const [book, set] = useState<Book>(),
    [busy, lock] = useState(true),
    [message, tell] = useState(""),
    [kind, change] = useState("equipment"),
    [filter, choose] = useState("");
  const retry = useRef({ key: "", data: "" });
  async function load(body?: object, form?: HTMLFormElement) {
    lock(true);
    tell("");
    let saved = false;
    try {
      if (body) {
        const data = JSON.stringify(body);
        if (retry.current.data !== data)
          retry.current = { data, key: crypto.randomUUID() };
        await api("logistics", { ...body, request_id: retry.current.key });
        saved = true;
        retry.current = { data: "", key: "" };
        form?.reset();
      }
      const result = await api("logistics");
      if ("resources" in result) set(result);
      if (saved) tell("Saved.");
    } catch (e) {
      set(undefined);
      tell(saved ? "Saved. Refresh logistics." : String(e));
    } finally {
      lock(false);
    }
  }
  useEffect(() => {
    void load();
  }, []);
  function list(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const form = e.currentTarget,
      values = new FormData(form);
    void load(
      {
        action: "list",
        kind,
        site: values.get("site"),
        name: values.get("name"),
        price: Number(values.get("price")),
        ...(kind === "vehicle"
          ? { capacity: Number(values.get("capacity")) }
          : {}),
      },
      form,
    );
  }
  const rows =
    book?.resources.filter((r) => !filter || r.district === filter) ?? [];
  return (
    <fieldset disabled={busy} className="livestock production">
      <article>
        <span>Logistics · Pilot</span>
        <h2>Transport and equipment hire</h2>
        <p>
          All times use your device clock. Hourly requests need provider acceptance. Fixed quotes are ready to book.
          Charges are estimates. No payments or live GPS tracking.
        </p>
        <button onClick={() => load()}>Refresh logistics</button>
        {!!sites.length && (
          <details>
            <summary>List a vehicle or equipment</summary>
            <p>
              Only the district and listing details are public. Use a sample
              name without contact details.
            </p>
            <form className="grid" onSubmit={list}>
              <label>
                Provider site
                <select name="site" required>
                  {sites.map((s) => (
                    <option key={s.id} value={s.id}>
                      {s.name}
                    </option>
                  ))}
                </select>
              </label>
              <label>
                Service type
                <select value={kind} onChange={(e) => change(e.target.value)}>
                  <option value="equipment">Equipment</option>
                  <option value="vehicle">Vehicle</option>
                </select>
              </label>
              <label>
                Listing name
                <input name="name" required maxLength={100} />
              </label>
              <label>
                Hourly rate (lisente)
                <input
                  name="price"
                  type="number"
                  min="1"
                  max="1000000000"
                  required
                />
              </label>
              {kind === "vehicle" && (
                <label>
                  Maximum packs
                  <input
                    name="capacity"
                    type="number"
                    min="1"
                    max="1000000"
                    required
                  />
                </label>
              )}
              <button>Publish listing</button>
            </form>
          </details>
        )}
      </article>
      <p role="status">{busy ? "Updating…" : message}</p>
      {book && (
        <>
          {book.demo.issues.map(issue => <CaseFile key={issue.id + issue.reason + issue.booking_state}
            issue={issue} save={load} photo={async id => {
              const result = await api("logistics/evidence/" + id);
              if (!("photo" in result)) throw Error("Evidence unavailable");
              return result.photo;
            }} />)}
          <Freight book={book} districts={districts} save={load} />
          <MyShares demo={book.demo} />
          {!!book.bookings.length && <h2>My bookings</h2>}
          {book.bookings.map((j) => (
            <Booking key={j.id} j={j} demo={book.demo} save={load} />
          ))}
          <article>
            <h3>Find a provider</h3>
            <label>
              Provider district
              <select value={filter} onChange={(e) => choose(e.target.value)}>
                <option value="">All districts</option>
                {districts.map((d) => (
                  <option key={d}>{d}</option>
                ))}
              </select>
            </label>
            {!rows.length && <p>No listings in this area yet.</p>}
          </article>
          {rows.map((r) => (
            <Listing
              key={r.id}
              r={r}
              sales={book.sales}
              districts={districts}
              save={load}
            />
          ))}
        </>
      )}
    </fieldset>
  );
}
