"use client";
import { FormEvent, useEffect, useState, useRef } from "react";
type Slot = { start: string; end: string };
type Resource = {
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
type Job = Slot & {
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
type Book = { resources: Resource[]; sales: Load[]; bookings: Job[] };
type Save = (body: object, form?: HTMLFormElement) => Promise<void>;
const money = (n: number) => "M" + (n / 100).toFixed(2);
const stamp = (v: string) => new Date(v).toLocaleString();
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
function Booking({ j, save }: { j: Job; save: Save }) {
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
      {vehicle && (
        <p>
          {j.product} · {j.packs} packs · {j.pickup} → {j.destination}
        </p>
      )}
      {j.sale && <small>Order {j.sale}</small>}
      {j.reference && <small>Tracking reference {j.reference}</small>}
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
  api: (path: string, body?: object) => Promise<Book | { id: string }>;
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
          All times use your device clock. Requests need provider acceptance.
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
          {!!book.bookings.length && <h2>My bookings</h2>}
          {book.bookings.map((j) => (
            <Booking key={j.id} j={j} save={load} />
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
