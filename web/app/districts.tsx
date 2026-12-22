"use client";
import { useState, useEffect, FormEvent } from "react";
type Cell = { district: string; week: string; code: string };
type Market = Cell & {
  offered: number;
  wanted: number;
  gap: number;
  price: number;
  sellers: number;
  buyers: number;
};
type Book = {
  latest: string;
  productionAllowed: boolean;
  side: "owner" | "buyer" | null;
  districts: string[];
  products: { name: string; unit: string; code: string }[];
  market: Market[];
  production: (Cell & { usable: number; contributors: number })[];
  mine: (Cell & {
    amount: number;
    id: string;
    active: boolean;
    price: number | null;
  })[];
};
const positions: Record<string, string> = {
  "Botha-Bothe": "1/3",
  Leribe: "1/2",
  Berea: "2/1",
  Mokhotlong: "2/4",
  Maseru: "3/1",
  "Thaba-Tseka": "3/3",
  Mafeteng: "4/1",
  "Mohale's Hoek": "4/2",
  "Qacha's Nek": "4/4",
  Quthing: "5/2",
};
const num = (n: number) =>
  n.toLocaleString("en-GB", { maximumFractionDigits: 4 });
const money = (n: number) => "M" + n.toFixed(2);
function week(start: string, i: number) {
  const d = new Date(start + "T00:00:00Z");
  d.setUTCDate(d.getUTCDate() - i * 7);
  return d.toISOString().slice(0, 10);
}
export default function Districts({
  api,
}: {
  api: (path: string, body?: object) => Promise<Book | { id: string }>;
}) {
  const [book, set] = useState<Book>(),
    [busy, lock] = useState(true),
    [msg, tell] = useState(""),
    [code, product] = useState("EGG"),
    [area, select] = useState("Leribe"),
    [offset, period] = useState(0),
    [mode, metric] = useState("gap");
  async function load(body?: object) {
    lock(true);
    tell("");
    let saved = false;
    try {
      if (body) {
        await api("districts", body);
        saved = true;
      }
      const b = await api("districts");
      if ("latest" in b) set(b);
      if (saved) tell("Survey updated.");
    } catch (e) {
      set(undefined);
      tell(saved ? "Saved. Refresh districts." : String(e));
    } finally {
      lock(false);
    }
  }
  useEffect(() => {
    void load();
  }, []);
  if (!book)
    return (
      <article>
        <p role="status">{busy ? "Loading districts…" : msg}</p>
        <button disabled={busy} onClick={() => load()}>
          Refresh districts
        </button>
      </article>
    );
  const item = book.products.find((p) => p.code === code)!;
  const dates = [0, 1, 2, 3].map((i) => week(book.latest, i)),
    start = dates[offset];
  const markets = book.market.filter((m) => m.code === code);
  const production = book.production.filter((p) => p.code === code);
  const values = book.districts.map((d) => {
    const m = markets.find((x) => x.week === start && x.district === d),
      p = production.find((x) => x.week === start && x.district === d);
    return {
      d,
      n:
        mode === "usable"
          ? p?.usable
          : mode === "offered"
            ? m?.offered
            : mode === "wanted"
              ? m?.wanted
              : m?.gap,
    };
  });
  const max = Math.max(...values.map((v) => v.n ?? 0));
  const own = book.mine.find((r) => r.week === book.latest && r.code === code);
  const seller = book.side === "owner";
  function send(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const f = new FormData(e.currentTarget);
    void load({
      action: "report",
      district: area,
      code,
      week: start,
      amount: f.get("amount"),
      consent: f.has("consent"),
      ...(seller
        ? { price_minor: Math.round(Number(f.get("price")) * 100) }
        : {}),
    });
  }
  return (
    <fieldset disabled={busy} className="livestock production">
      <div className="row">
        <h2>Lesotho district outlook</h2>
        <button onClick={() => load()}>Refresh districts</button>
      </div>
      <p role="status">{busy ? "Loading…" : msg}</p>
      <p>
        Reviewed pilot reports only. Missing figures are unknown. A survey gap
        means participants requested more than they offered. It cannot establish
        a food shortage.
      </p>
      <article>
        <div className="grid">
          <label>
            District product
            <select value={code} onChange={(e) => product(e.target.value)}>
              {book.products.map((p) => (
                <option value={p.code} key={p.code}>
                  {p.name} ({p.unit})
                </option>
              ))}
            </select>
          </label>
          <label>
            Week starting
            <select
              value={offset}
              onChange={(e) => period(Number(e.target.value))}
            >
              {dates.map((d, i) => (
                <option value={i} key={d}>
                  {d}
                </option>
              ))}
            </select>
          </label>
          <label>
            Map measure
            <select value={mode} onChange={(e) => metric(e.target.value)}>
              <option value="gap">Survey gap</option>
              <option value="offered">Offered</option>
              <option value="wanted">Requested</option>
              {book.productionAllowed && (
                <option value="usable">Usable production</option>
              )}
            </select>
          </label>
        </div>
        <p>
          <b>
            {values.filter((v) => v.n != null).length} of {values.length}{" "}
            districts reporting
          </b>{" "}
          · {item.unit} · Darker tiles show larger quantities. A dash means no
          reviewed figure.
        </p>
        <div
          style={{
            display: "grid",
            gridTemplateColumns: "repeat(4,minmax(0,1fr))",
            gap: 6,
            marginBottom: 16,
          }}
        >
          {values.map(({ d, n }) => (
            <button
              key={d}
              aria-pressed={area === d}
              onClick={() => select(d)}
              style={{
                gridArea: positions[d],
                fontSize: "clamp(11px,2vw,16px)",
                padding: "10px 2px",
                height: "auto",
                background:
                  n == null
                    ? "#edf0ec"
                    : n > max / 2
                      ? "#185941"
                      : n > 0
                        ? "#a6d7ba"
                        : "#ddf4de",
                color: n != null && n > max / 2 ? "white" : "#18362a",
              }}
            >
              {d}
              <br />
              {n == null ? "—" : num(n)}
            </button>
          ))}
        </div>
        <small>
          Schematic district positions · Select a tile to see four weeks of
          results.
        </small>
      </article>
      <article>
        <h3>
          {area} · {item.name}
        </h3>
        {dates.map((d, i) => {
          const m = markets.find((x) => x.week === d && x.district === area),
            p = production.find((x) => x.week === d && x.district === area);
          const prior = markets.find(
            (x) => x.week === dates[i + 1] && x.district === area,
          );
          return (
            <div
              key={d}
              style={{
                padding: 12,
                background: d === start ? "#e9f4e7" : "white",
                borderBottom: "1px solid #d6ded8",
              }}
            >
              <strong>{d}</strong>
              {book.productionAllowed && (
                <div>
                  {p
                    ? "Usable production " +
                      num(p.usable) +
                      " " +
                      item.unit +
                      " · " +
                      p.contributors +
                      " workspaces"
                    : "No reviewed production"}
                </div>
              )}
              {m ? (
                <>
                  <div>
                    Offered {num(m.offered)} · Requested {num(m.wanted)}{" "}
                    {item.unit}
                  </div>
                  <b>
                    {m.gap > 0
                      ? "Review gap of " + num(m.gap) + " " + item.unit
                      : "No survey gap"}
                  </b>
                  <div>
                    Median asking price {money(m.price)} per {item.unit}{" "}
                    {prior &&
                      " · " +
                        (m.price === prior.price
                          ? "Unchanged"
                          : (m.price > prior.price ? "Up " : "Down ") +
                            money(Math.abs(m.price - prior.price))) +
                        " since previous week"}
                  </div>
                  <small>
                    {m.sellers} seller and {m.buyers} buyer workspaces
                  </small>
                </>
              ) : (
                <div>No reviewed market survey</div>
              )}
            </div>
          );
        })}
      </article>
      {book.side && (
        <article>
          <h3>Voluntary market survey</h3>
          {offset !== 0 ? (
            <p>Select the latest week to report.</p>
          ) : own ? (
            <p>Report already recorded for this product and week.</p>
          ) : (
            <form key={area + code + start} onSubmit={send}>
              <p>
                {area} · {item.name} · Week starting {start}. Select another
                tile to change district. One report per product per workspace,
                even after withdrawal. Use synthetic figures only.
              </p>
              <div className="grid">
                <label>
                  {seller ? "Quantity offered" : "Quantity requested"} (
                  {item.unit})
                  <input
                    required
                    name="amount"
                    type="number"
                    min={["each", "bale"].includes(item.unit) ? 1 : 0.0001}
                    max={100000000}
                    step={["each", "bale"].includes(item.unit) ? 1 : 0.0001}
                  />
                </label>
                {seller && (
                  <label>
                    Asking price (M per {item.unit})
                    <input
                      required
                      name="price"
                      type="number"
                      step="0.01"
                      min="0.01"
                      max={1000000}
                    />
                  </label>
                )}
              </div>
              <label>
                <input
                  type="checkbox"
                  style={{ width: "auto" }}
                  name="consent"
                  required
                />
                Include this report in the iFarm research pilot for up to 28
                days. Registered owners, managers and buyers can see reviewed
                district aggregates. Withdrawal hides affected results on
                refresh. Previous views cannot be recalled.
              </label>
              <button>Submit weekly report</button>
            </form>
          )}
          {book.mine.map((r) => (
            <div key={r.id} className="row">
              <span>
                {r.week} · {r.district} · {r.code} · {num(r.amount)}{" "}
                {r.price != null && money(r.price)}
              </span>
              {r.active ? (
                <button
                  onClick={() => load({ action: "withdraw", report: r.id })}
                >
                  Withdraw report
                </button>
              ) : (
                <b>Sharing ended</b>
              )}
            </div>
          ))}
        </article>
      )}
    </fieldset>
  );
}
