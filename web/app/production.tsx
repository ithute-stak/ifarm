"use client";
import { FormEvent, useEffect, useState, useRef } from "react";

type Site = { id: string; name: string };
type Group = Site & {
  species: string;
  count: number;
  layers: number;
  started: string;
  last_day?: string;
};
type Season = {
  id: string;
  product: string;
  field: string;
  unit: string;
  planted: string;
  variety: string;
};
type Totals = {
  product: string;
  unit: string;
  gross: number;
  usable: number;
  rejected: number;
  feed: number | null;
  deaths: number | null;
};
type Run = Totals & {
  id: string;
  day: string;
  source: string;
  closing: number | null;
  status: string | null;
  lot: string | null;
  free: number;
  code: string;
};
type Report = {
  groups: Group[];
  seasons: Season[];
  totals: Totals[];
  runs: Run[];
  cash: null | {
    income: number;
    expenses: number;
    net: number;
    entries: { id: string; day: string; minor: number; category: string }[];
  };
};
type Props = {
  manager: boolean;
  api: (path: string, body?: object) => Promise<any>;
  refresh: () => Promise<unknown>;
};
const price = (v: number) => "M" + (v / 100).toFixed(2);
const day = (offset = 0) =>
  new Intl.DateTimeFormat("sv-SE", { timeZone: "Africa/Maseru" }).format(
    new Date(Date.now() - offset * 86400000),
  );
function amount(
  label: string,
  name: string,
  value?: number,
  step = "1",
  min = "0",
) {
  return (
    <label>
      {label}
      <input
        required
        type="number"
        name={name}
        step={step}
        min={min}
        defaultValue={value}
      />
    </label>
  );
}
function dateField(label: string) {
  return (
    <label>
      {label}
      <input required name="day" type="date" max={day()} defaultValue={day()} />
    </label>
  );
}
function nameField(label: string, name: string) {
  return (
    <label>
      {label}
      <input required name={name} maxLength={90} />
    </label>
  );
}
function error(e: unknown) {
  return e instanceof Error
    ? e.message
    : "Unable to update production records.";
}
export default function Production({ api, manager, refresh }: Props) {
  const [sites, list] = useState<Site[]>([]),
    [site, choose] = useState(""),
    [report, show] = useState<Report>();
  const [range, dates] = useState({ start: day(29), end: day() }),
    [busy, lock] = useState(true),
    [notice, tell] = useState("");
  const [species, change] = useState("chicken"),
    [group, select] = useState(""),
    [crop, plant] = useState("");
  const pending = useRef(new Map<string, string>());
  const selected =
    report?.groups.find((g) => g.id === group) || report?.groups[0];
  const season =
    report?.seasons.find((c) => c.id === crop) || report?.seasons[0];
  const poultry = selected?.species === "chicken";
  const unit = poultry
    ? "eggs"
    : selected?.species === "sheep"
      ? "kg wool"
      : "litres milk";
  const msg = useRef<HTMLParagraphElement>(null);
  async function load(id: string, period = range) {
    const data = await api("production/report", { site: id, ...period });
    show(data);
  }
  useEffect(() => {
    let alive = true;
    api("production/sites")
      .then(async (items) => {
        if (!alive) return;
        list(items);
        if (items.length) {
          choose(items[0].id);
          await load(items[0].id);
        }
      })
      .catch((e) => tell(error(e)))
      .finally(() => lock(false));
    return () => {
      alive = false;
    };
  }, []);
  async function filter(id: string, period = range) {
    tell("");
    lock(true);
    try {
      await load(id, period);
      choose(id);
      dates(period);
      select("");
      plant("");
    } catch (e) {
      tell(error(e));
    } finally {
      lock(false);
    }
  }
  async function save(
    e: FormEvent<HTMLFormElement>,
    action: string,
    extra: object = {},
  ) {
    e.preventDefault();
    const form = e.currentTarget;
    const values = Object.fromEntries(new FormData(form));
    const payload: Record<string, unknown> = {
      action,
      site,
      ...values,
      ...extra,
    };
    if (values.until)
      payload.until = new Date(String(values.until)).toISOString();
    if (!values.moisture) delete payload.moisture;
    const fingerprint = JSON.stringify(payload);
    const request_id = pending.current.get(fingerprint) || crypto.randomUUID();
    pending.current.set(fingerprint, request_id);
    tell("");
    lock(true);
    let committed = false;
    try {
      const result = await api("production", { ...payload, request_id });
      committed = true;
      form.reset();
      if (action === "group") {
        select(result.id);
        change("chicken");
      }
      const entered = String(values.day || "");
      const period =
        entered && (entered < range.start || entered > range.end)
          ? { start: entered, end: entered }
          : range;
      await load(site, period);
      dates(period);
      await refresh();
      pending.current.delete(fingerprint);
      tell(
        action === "publish"
          ? "Offer published."
          : result.usable === null
            ? "Entry saved."
            : result.lot
              ? "Saved · " +
                result.usable +
                " units added to pending inventory."
              : "Saved with no usable output.",
      );
    } catch (e) {
      tell(
        committed
          ? "Entry saved. Refresh to check the balance before continuing."
          : error(e),
      );
    } finally {
      lock(false);
      msg.current?.scrollIntoView({ block: "nearest" });
    }
  }
  return (
    <fieldset className="production" disabled={busy}>
      <p ref={msg} role="status">
        {busy ? "Updating records…" : notice}
      </p>
      {!busy && !sites.length && (
        <article>
          {manager
            ? "Register a farm under Farm first."
            : "Ask your farm owner for a site assignment."}
        </article>
      )}
      {site && (
        <>
          <article>
            <form
              className="grid"
              key={site + range.start + range.end}
              onSubmit={(e) => {
                e.preventDefault();
                const v = new FormData(e.currentTarget);
                filter(String(v.get("site")), {
                  start: String(v.get("start")),
                  end: String(v.get("end")),
                });
              }}
            >
              <label>
                Production site
                <select
                  name="site"
                  value={site}
                  onChange={(e) => filter(e.target.value)}
                >
                  {sites.map((s) => (
                    <option key={s.id} value={s.id}>
                      {s.name}
                    </option>
                  ))}
                </select>
              </label>
              <label>
                From
                <input
                  name="start"
                  type="date"
                  defaultValue={range.start}
                  required
                />
              </label>
              <label>
                Through
                <input
                  name="end"
                  type="date"
                  defaultValue={range.end}
                  required
                />
              </label>
              <button>Apply dates</button>
            </form>
            <small>
              Reporting period · {range.start} to {range.end} · Maseru time
            </small>
          </article>
          {report && (
            <section key={site}>
              <div className="metricGrid">
                {report.totals.map((t) => (
                  <article key={t.product}>
                    <span>
                      {t.product} · {t.unit}
                    </span>
                    <h2>{t.usable} usable</h2>
                    <meter
                      max={t.gross || 1}
                      value={t.usable}
                      aria-label="Usable output"
                    />
                    <p>
                      {t.gross} produced · {t.rejected} rejected
                    </p>
                    {t.deaths !== null && (
                      <small>
                        Feed {t.feed} kg · {t.deaths} deaths
                      </small>
                    )}
                  </article>
                ))}
              </div>
              {!report.totals.length && (
                <article>
                  No measured production in this period. Forecasts stay separate
                  from stock.
                </article>
              )}
              {report.cash && (
                <article>
                  <h3>Farm cash summary</h3>
                  <div className="stats">
                    <b>Income {price(report.cash.income)}</b>
                    <b>Costs {price(report.cash.expenses)}</b>
                    <b>Balance {price(report.cash.net)}</b>
                  </div>
                  <small>
                    Recorded cash only. Unpaid orders and unrecorded costs are
                    excluded.
                  </small>
                </article>
              )}
              {manager && (
                <details>
                  <summary>Register a flock or herd</summary>
                  <form className="grid" onSubmit={(e) => save(e, "group")}>
                    {nameField("Group name", "name")}
                    <label>
                      Animal group
                      <select
                        name="species"
                        value={species}
                        onChange={(e) => change(e.target.value)}
                      >
                        <option value="chicken">Chickens · eggs</option>
                        <option value="cattle">Cattle · milk</option>
                        <option value="sheep">Sheep · wool</option>
                      </select>
                    </label>
                    {dateField("Start date")}
                    {amount("Opening headcount", "count", undefined, "1", "1")}
                    {species === "chicken" &&
                      amount("Opening laying hens", "layers")}
                    <button>Register group</button>
                  </form>
                </details>
              )}
              {selected && (
                <article>
                  <h3>Daily animal production</h3>
                  <label>
                    Flock or herd
                    <select
                      value={selected.id}
                      onChange={(e) => select(e.target.value)}
                    >
                      {report.groups.map((g) => (
                        <option key={g.id} value={g.id}>
                          {g.name} · {g.species}
                        </option>
                      ))}
                    </select>
                  </label>
                  <p>
                    Current headcount {selected.count} ·{" "}
                    {selected.last_day
                      ? "Last entry " + selected.last_day
                      : "Started " + selected.started}
                  </p>
                  <small>
                    Save one entry per group per day in date order. Review
                    counts before saving.
                  </small>
                  <form
                    key={selected.id + selected.last_day}
                    className="grid"
                    onSubmit={(e) =>
                      save(e, "daily", {
                        group_id: selected.id,
                        ...(!poultry ? { layers: 0 } : {}),
                      })
                    }
                  >
                    {dateField("Record date")}
                    {amount("Animals added", "additions", 0)}
                    {amount("Animals sold or moved", "departures", 0)}
                    {amount("Deaths", "deaths", 0)}
                    {poultry &&
                      amount("Closing laying hens", "layers", selected.layers)}
                    {amount("Feed used (kg)", "feed_kg", undefined, "0.001")}
                    {amount(
                      "Gross " + unit,
                      "gross",
                      undefined,
                      poultry ? "1" : "0.0001",
                    )}
                    {amount(
                      "Rejected " + unit,
                      "rejected",
                      0,
                      poultry ? "1" : "0.0001",
                    )}
                    <button>Save daily record</button>
                  </form>
                </article>
              )}
              {manager && (
                <>
                  <details>
                    <summary>Record a crop harvest</summary>
                    {!season ? (
                      <p>
                        Plan a crop in Land or Crops before recording its
                        harvest.
                      </p>
                    ) : (
                      <>
                        <label>
                          Crop season
                          <select
                            value={season.id}
                            onChange={(e) => plant(e.target.value)}
                          >
                            {report.seasons.map((t) => (
                              <option key={t.id} value={t.id}>
                                {t.field} · {t.product} · {t.variety} ·{" "}
                                {t.planted}
                              </option>
                            ))}
                          </select>
                        </label>
                        <form
                          className="grid"
                          key={season.id}
                          onSubmit={(e) =>
                            save(e, "harvest", { season: season.id })
                          }
                        >
                          {dateField("Harvest date")}
                          {nameField("Unique batch code", "batch")}
                          {nameField("Grade", "grade")}
                          {amount(
                            "Gross " + season.unit,
                            "gross",
                            undefined,
                            season.unit === "each" ? "1" : "0.0001",
                            season.unit === "each" ? "1" : "0.0001",
                          )}
                          {amount(
                            "Rejected " + season.unit,
                            "rejected",
                            0,
                            season.unit === "each" ? "1" : "0.0001",
                          )}
                          {season.product === "MAIZE" && (
                            <label>
                              Moisture % (optional)
                              <input
                                type="number"
                                min={0}
                                max={100}
                                step="any"
                                name="moisture"
                              />
                            </label>
                          )}
                          <button>Save harvest</button>
                        </form>
                      </>
                    )}
                  </details>
                  <details>
                    <summary>Record income or an expense</summary>
                    <form className="grid" onSubmit={(e) => save(e, "cash")}>
                      <label>
                        Direction
                        <select name="direction">
                          <option value="expense">Expense</option>
                          <option value="income">Income</option>
                        </select>
                      </label>
                      {dateField("Transaction date")}
                      {nameField("Category", "category")}
                      {amount(
                        "Amount (lisente)",
                        "amount_minor",
                        undefined,
                        "1",
                        "1",
                      )}
                      <button>Save cash entry</button>
                    </form>
                    {report.cash?.entries.map((x) => (
                      <div className="member" key={x.id}>
                        {x.day} · {x.category}
                        <b>{price(x.minor)}</b>
                      </div>
                    ))}
                  </details>
                </>
              )}
              <h3>Production history</h3>
              {report.runs.map((r) => (
                <article key={r.id}>
                  <span>
                    {r.day} · {r.source} · {r.product}
                  </span>
                  <h3>
                    {r.usable} {r.unit} usable
                  </h3>
                  <p>
                    {r.gross} gross · {r.rejected} rejected{" "}
                    {r.closing !== null &&
                      "· " + r.closing + " animals remaining"}
                  </p>
                  {r.lot && (
                    <small>
                      {r.code} · {r.status} · {r.free} unreserved
                    </small>
                  )}
                  {manager && r.status === "pending" && (
                    <details>
                      <summary>Review and offer for sale</summary>
                      <p>
                        Check the grade, sale eligibility and pack size. This
                        publishes the available quantity.
                      </p>
                      <form
                        className="grid"
                        onSubmit={(e) => save(e, "publish", { lot: r.lot })}
                      >
                        {nameField("Pack name", "pack")}
                        {amount(
                          "Units per pack",
                          "size",
                          r.product === "EGG" ? 30 : 1,
                          r.unit === "each" ? "1" : "0.0001",
                          r.unit === "each" ? "1" : "0.0001",
                        )}
                        {amount(
                          "Price per pack (lisente)",
                          "price_minor",
                          undefined,
                          "1",
                          "1",
                        )}
                        <label>
                          Offer ends (device time)
                          <input type="datetime-local" name="until" required />
                        </label>
                        <button>Publish offer</button>
                      </form>
                    </details>
                  )}
                </article>
              ))}
            </section>
          )}
        </>
      )}
    </fieldset>
  );
}
