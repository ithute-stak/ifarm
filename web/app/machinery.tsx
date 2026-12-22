"use client";
import { FormEvent, useEffect, useRef, useState } from "react";
type Place = { id: string; name: string };
type EventRow = {
  id: string;
  day: string;
  kind: string;
  note: string;
  minutes: number;
  fuel: number;
  paid: number;
  due: string | null;
};
type Asset = Place & {
  tag: string;
  farm: string;
  site: string;
  acquired: string;
  cost: number;
  residual: number;
  life: number;
  value: number;
  depreciation: number;
  due: string;
  down: boolean;
  listed: boolean;
  open: number;
  price: number;
  minutes: number;
  fuel: number;
  paid: number;
  revision: number;
  last: string;
  history: EventRow[];
};
type Book = {
  today: string;
  owner: boolean;
  sites: Place[];
  resources: (Place & { site: string; listed: boolean })[];
  assets: Asset[];
};
const money = (n: number) =>
  "M" +
  (n / 100).toLocaleString("en-GB", {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  });
const hours = (n: number) => Math.floor(n / 60) + " h " + (n % 60) + " min";
function amount(name: string, label: string, zero = false) {
  return (
    <label>
      {label} (M)
      <input
        type="number"
        step="0.01"
        name={name}
        required
        min={zero ? 0 : 0.01}
        max={name === "price" ? 10000000 : 1000000000}
        defaultValue={zero ? "0" : ""}
      />
    </label>
  );
}
export default function Machinery({
  api,
}: {
  api: (path: string, body?: object) => Promise<Book | { id: string }>;
}) {
  const [book, set] = useState<Book>(),
    [msg, tell] = useState(""),
    [busy, lock] = useState(true),
    [selected, pick] = useState(""),
    [source, link] = useState(""),
    [op, action] = useState("use"),
    [expense, charge] = useState(false);
  const a = book?.assets.find((x) => x.id === selected) ?? book?.assets[0];
  const retry = useRef({ key: "", data: "" });
  async function load(body?: object, form?: HTMLFormElement) {
    lock(true);
    tell("");
    let saved = false;
    try {
      if (body) {
        const data = JSON.stringify(body);
        if (retry.current.data !== data)
          retry.current = { key: crypto.randomUUID(), data };
        const result = await api("machinery", {
          ...body,
          request_id: retry.current.key,
        });
        if ("action" in body && body.action === "register" && "id" in result)
          pick(result.id);
        retry.current = { key: "", data: "" };
        saved = true;
        form?.reset();
      }
      const b = await api("machinery");
      if ("assets" in b) {
        set(b);
        link("");
        action("use");
        charge(false);
      }
      if (saved) tell("Machinery updated.");
    } catch (err) {
      set(undefined);
      tell(saved ? "Saved. Refresh machinery." : String(err));
    } finally {
      lock(false);
    }
  }
  useEffect(() => {
    void load();
  }, []);
  function submit(kind: string) {
    return (ev: FormEvent<HTMLFormElement>) => {
      ev.preventDefault();
      const form = ev.currentTarget,
        f = new FormData(form);
      const minor = (key: string) => Math.round(Number(f.get(key)) * 100);
      if (kind === "register") {
        void load(
          {
            action: kind,
            ...Object.fromEntries(f),
            cost: minor("cost"),
            residual: minor("residual"),
            life: Number(f.get("life")),
            ...(source ? { resource: source } : {}),
          },
          form,
        );
      } else if (a) {
        const values =
          kind === "publish"
            ? { price: minor("price") }
            : {
                day: f.get("day"),
                note: f.get("note"),
                ...(kind === "use"
                  ? {
                      minutes: Number(f.get("minutes")),
                      fuel: Math.round(Number(f.get("fuel")) * 1000),
                    }
                  : {}),
                ...(kind === "service" ? { due: f.get("due") } : {}),
                ...(f.has("paid")
                  ? { paid: minor("paid"), confirmed: f.has("confirmed") }
                  : {}),
              };
        void load(
          { action: kind, resource: a.id, revision: a.revision, ...values },
          form,
        );
      }
    };
  }
  const kind = a?.down ? "repair" : op;
  return (
    <fieldset className="livestock production" disabled={busy}>
      <div className="row">
        <h2>Farm machinery</h2>
        <button onClick={() => load()}>Refresh machinery</button>
      </div>
      <p role="status">{busy ? "Loading equipment…" : msg}</p>
      {book && (
        <>
          <div className="stats">
            <b>{book.assets.length} registered</b>
            <b>{book.assets.filter((x) => x.down).length} out of service</b>
            <b>
              {book.assets.filter((x) => x.due <= book.today).length} due for
              service
            </b>
          </div>
          {book.owner &&
            (!book.sites.length ? (
              <p>Register a farm first.</p>
            ) : (
              <details>
                <summary>Register machinery</summary>
                <p>
                  Link existing rental equipment to preserve its bookings. New
                  equipment stays private until you publish it. Review the
                  valuation before saving.
                </p>
                <form className="grid" onSubmit={submit("register")}>
                  <label>
                    Equipment source
                    <select
                      value={source}
                      onChange={(e) => link(e.target.value)}
                    >
                      <option value="">New private equipment</option>
                      {book.resources.map((r) => (
                        <option value={r.id} key={r.id}>
                          {r.name} · {r.site} ·{" "}
                          {r.listed ? "Listed" : "Private"}
                        </option>
                      ))}
                    </select>
                  </label>
                  {!source && (
                    <>
                      <label>
                        Equipment name
                        <input name="name" required maxLength={100} />
                      </label>
                      <label>
                        Equipment site
                        <select name="site">
                          {book.sites.map((s) => (
                            <option key={s.id} value={s.id}>
                              {s.name}
                            </option>
                          ))}
                        </select>
                      </label>
                    </>
                  )}
                  <label>
                    Asset tag
                    <input name="tag" required maxLength={100} />
                  </label>
                  <label>
                    Acquisition date
                    <input name="day" type="date" required max={book.today} />
                  </label>
                  {amount("cost", "Acquisition cost")}
                  {amount("residual", "Residual value", true)}
                  <label>
                    Useful life in months
                    <input
                      type="number"
                      name="life"
                      min="1"
                      max="600"
                      required
                    />
                  </label>
                  <label>
                    First service due
                    <input name="due" type="date" required />
                  </label>
                  <button>Save machinery</button>
                </form>
              </details>
            ))}
          {a ? (
            <>
              <label>
                Choose machinery
                <select
                  value={a.id}
                  onChange={(e) => {
                    pick(e.target.value);
                    action("use");
                    charge(false);
                  }}
                >
                  {book.assets.map((x) => (
                    <option key={x.id} value={x.id}>
                      {x.tag} · {x.name}
                      {x.down ? " · Out of service" : ""}
                      {x.due <= book.today ? " · Service due" : ""}
                    </option>
                  ))}
                </select>
              </label>
              <div key={a.id + a.revision}>
                <article>
                  <h3>
                    {a.name} · {a.tag}
                  </h3>
                  <p>
                    {a.farm} · {a.site} · Acquired {a.acquired}
                  </p>
                  <div className="stats">
                    <b>{a.down ? "Out of service" : "Operational"}</b>
                    <b>
                      {a.due <= book.today ? "Service due" : "Next service"} ·{" "}
                      {a.due}
                    </b>
                  </div>
                  <p>
                    {a.listed
                      ? a.down
                        ? "Rental suspended"
                        : "Listed for " + money(a.price) + " per hour"
                      : "Private equipment"}{" "}
                    · {a.open} open bookings
                  </p>
                  {a.down && (
                    <p>
                      New bookings and handovers are blocked. Existing bookings
                      remain open for cancellation or return. Recording a repair
                      restores any suspended listing.
                    </p>
                  )}
                  {book.owner && !a.down && !a.listed && (
                    <details>
                      <summary>Offer for hire</summary>
                      <form className="grid" onSubmit={submit("publish")}>
                        {amount("price", "Hourly hire rate")}
                        <button>Publish in Logistics</button>
                      </form>
                    </details>
                  )}
                  <h3>Estimated value {money(a.value)}</h3>
                  <p>
                    Acquisition {money(a.cost)} · Residual {money(a.residual)} ·
                    Depreciation {money(a.depreciation)} over a {a.life}-month
                    useful life.
                  </p>
                  <small>
                    Straight-line estimate for completed months. Acquisition and
                    depreciation do not change recorded cash.
                  </small>
                </article>
                <article>
                  <h3>Operating totals</h3>
                  <div className="stats">
                    <b>{hours(a.minutes)}</b>
                    <b>{a.fuel / 1000} L fuel</b>
                    <b>Paid {money(a.paid)}</b>
                  </div>
                  {a.minutes > 0 && (
                    <p>
                      {((a.fuel * 60) / 1000 / a.minutes).toFixed(2)} L per hour
                      · {money((a.paid * 60) / a.minutes)} per hour including
                      service and repairs
                    </p>
                  )}
                  {a.down && !book.owner ? (
                    <p>Ask the owner to record a completed repair.</p>
                  ) : (
                    <>
                      <h3>
                        {a.down ? "Record completed repair" : "Activity log"}
                      </h3>
                      {!a.down && (
                        <label>
                          Activity type
                          <select
                            value={op}
                            onChange={(e) => {
                              action(e.target.value);
                              charge(false);
                            }}
                          >
                            <option value="use">Equipment use</option>
                            <option value="service">Scheduled service</option>
                            <option value="breakdown">Report breakdown</option>
                          </select>
                        </label>
                      )}
                      <form key={kind} className="grid" onSubmit={submit(kind)}>
                        <label>
                          Activity date
                          <input
                            type="date"
                            name="day"
                            min={a.last}
                            max={book.today}
                            defaultValue={book.today}
                            required
                          />
                        </label>
                        <label>
                          Activity note
                          <input name="note" required maxLength={100} />
                        </label>
                        {kind === "use" && (
                          <>
                            <label>
                              Operating minutes
                              <input
                                name="minutes"
                                type="number"
                                min="1"
                                max="1440"
                                required
                              />
                            </label>
                            <label>
                              Fuel used (litres)
                              <input
                                name="fuel"
                                type="number"
                                step="0.001"
                                min="0"
                                max="10000"
                                required
                              />
                            </label>
                          </>
                        )}
                        {kind === "service" && (
                          <label>
                            Next service date
                            <input name="due" type="date" required />
                          </label>
                        )}
                        {kind !== "breakdown" && (
                          <>
                            <label>
                              <input
                                type="checkbox"
                                style={{ width: "auto" }}
                                checked={expense}
                                onChange={(e) => charge(e.target.checked)}
                              />
                              Record a paid cost
                            </label>
                            {expense && (
                              <>
                                {amount("paid", "Amount paid")}
                                <label>
                                  <input
                                    type="checkbox"
                                    name="confirmed"
                                    required
                                    style={{ width: "auto" }}
                                  />
                                  I paid this cost on the activity date and have
                                  not entered it in Accounting.
                                </label>
                              </>
                            )}
                          </>
                        )}
                        <button>
                          {kind === "breakdown"
                            ? "Mark out of service"
                            : kind === "repair"
                              ? "Confirm repair"
                              : kind === "service"
                                ? "Save service"
                                : "Save usage"}
                        </button>
                      </form>
                    </>
                  )}
                </article>
                <article>
                  <h3>Recent activity · up to 50 records</h3>
                  {!a.history.length && <p>No activity yet.</p>}
                  {a.history.map((h) => (
                    <p key={h.id}>
                      <strong>
                        {h.day} · {h.kind}
                      </strong>{" "}
                      · {h.note}
                      {h.minutes > 0 &&
                        " · " + hours(h.minutes) + " · " + h.fuel / 1000 + " L"}
                      {h.due && " · Next service " + h.due}
                      {h.paid > 0 && " · " + money(h.paid)}
                    </p>
                  ))}
                </article>
              </div>
            </>
          ) : (
            <p>No machinery registered yet.</p>
          )}
        </>
      )}
    </fieldset>
  );
}
