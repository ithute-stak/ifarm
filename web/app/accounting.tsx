"use client";
import { FormEvent, useEffect, useRef, useState } from "react";
type Summary = { name: string; income: number; expenses: number };
type Plan = {
  opening: number;
  expected: number;
  budget: number;
  remaining: number;
  balance: number;
  projected: number;
  revision: number;
};
type Farm = Summary & {
  id: string;
  net: number;
  unassigned: number;
  collected: number;
  cooperative: number;
  plan: Plan | null;
  categories: Summary[];
  costs: {
    name: string;
    units: number | null;
    unit: string;
    cost: number | null;
    perUnit: number | null;
  }[];
  entries: {
    id: string;
    day: string;
    amount: number;
    category: string;
    product: string | null;
  }[];
};
type Book = {
  month: string;
  today: string;
  farms: Farm[];
  products: { code: string; name: string }[];
  groups: { name: string; orders: number; gross: number }[];
};
function money(n: number) {
  return (
    (n < 0 ? "−M" : "M") +
    (Math.abs(n) / 100).toLocaleString("en-GB", {
      minimumFractionDigits: 2,
      maximumFractionDigits: 2,
    })
  );
}
function amount(label: string, name: string, value?: number) {
  return (
    <label>
      {label} (M)
      <input
        type="number"
        name={name}
        step="0.01"
        required
        min={name === "opening" ? -100000000 : name === "amount" ? 0.01 : 0}
        max={100000000}
        defaultValue={value == null ? "" : (value / 100).toFixed(2)}
      />
    </label>
  );
}
export default function Accounting({
  api,
}: {
  api: (path: string, body?: object) => Promise<Book | { id: string }>;
}) {
  const [book, set] = useState<Book>(),
    [busy, lock] = useState(true),
    [msg, tell] = useState(""),
    [farm, pick] = useState(""),
    [month, choose] = useState("");
  const retry = useRef({ key: "", data: "" });
  const f = book?.farms.find((x) => x.id === farm) ?? book?.farms[0],
    plan = f?.plan;
  async function load(period: string, body?: object, form?: HTMLFormElement) {
    lock(true);
    tell("");
    let saved = false;
    try {
      if (body) {
        const data = JSON.stringify(body);
        if (data !== retry.current.data)
          retry.current = { key: crypto.randomUUID(), data };
        await api("accounting", { ...body, request_id: retry.current.key });
        retry.current = { key: "", data: "" };
        saved = true;
        form?.reset();
      }
      const b = await api(
        period ? "accounting/" + period + "-01" : "accounting",
      );
      if ("farms" in b) {
        set(b);
        choose(b.month.slice(0, 7));
      }
      if (saved) tell("Cashbook updated.");
    } catch (e) {
      set(undefined);
      tell(saved ? "Saved. Refresh accounting." : String(e));
    } finally {
      lock(false);
    }
  }
  useEffect(() => {
    void load("");
  }, []);
  function submit(action: "entry" | "plan") {
    return (e: FormEvent<HTMLFormElement>) => {
      e.preventDefault();
      if (!f || !book) return;
      const data = new FormData(e.currentTarget);
      const minor = (k: string) => Math.round(Number(data.get(k)) * 100);
      const values =
        action === "entry"
          ? {
              direction: data.get("direction"),
              day: data.get("day"),
              product: data.get("product") || null,
              category: data.get("category"),
              amount: minor("amount"),
            }
          : {
              day: book.month,
              revision: plan?.revision ?? 0,
              opening: minor("opening"),
              expected: minor("expected"),
              budget: minor("budget"),
            };
      void load(month, { action, farm: f.id, ...values }, e.currentTarget);
    };
  }
  const end = book
    ? new Date(Date.UTC(Number(month.slice(0, 4)), Number(month.slice(5)), 0))
        .toISOString()
        .slice(0, 10)
    : "";
  return (
    <fieldset className="livestock production" disabled={busy}>
      <div className="row">
        <h2>Farm accounting</h2>
        <button onClick={() => load(month)}>Refresh accounting</button>
      </div>
      <p role="status">{busy ? "Loading cashbook…" : msg}</p>
      {book && (
        <>
          <div className="grid">
            {f && (
              <label>
                Reporting farm
                <select value={f.id} onChange={(e) => pick(e.target.value)}>
                  {book.farms.map((x) => (
                    <option key={x.id} value={x.id}>
                      {x.name}
                    </option>
                  ))}
                </select>
              </label>
            )}
            <label>
              Reporting month
              <input
                type="month"
                value={month}
                min="1900-01"
                max="9998-12"
                onChange={(e) => {
                  if (e.target.value && e.target.validity.valid)
                    void load(e.target.value);
                }}
              />
            </label>
          </div>
          {!f && <p>Register a farm to start recording cash.</p>}
          {f && (
            <div key={month + f.id}>
              <article>
                <h3>Cash profit and loss · {month}</h3>
                <div className="stats">
                  <b>Income {money(f.income)}</b>
                  <b>Expenses {money(f.expenses)}</b>
                  <b>Net cash {money(f.net)}</b>
                </div>
                <p>
                  Includes cash entered under Production. Record each receipt or
                  payment once. Unpaid sales and simulated payments stay outside
                  these totals.
                </p>
                {f.categories.map((c) => (
                  <div key={c.name} className="row">
                    <strong>{c.name}</strong>
                    <span>
                      In {money(c.income)} · Out {money(c.expenses)}
                    </span>
                  </div>
                ))}
              </article>
              {book.month <= book.today && (
                <article>
                  <h3>Record cash</h3>
                  <form className="grid" onSubmit={submit("entry")}>
                    <label>
                      Cash date
                      <input
                        type="date"
                        required
                        name="day"
                        min={book.month}
                        max={end < book.today ? end : book.today}
                        defaultValue={end < book.today ? end : book.today}
                      />
                    </label>
                    <label>
                      Cash direction
                      <select name="direction">
                        <option value="expense">Expense</option>
                        <option value="income">Income</option>
                      </select>
                    </label>
                    <label>
                      Cash category
                      <input
                        name="category"
                        required
                        maxLength={90}
                        list="cash-types"
                        placeholder="Wages, feed or produce sales"
                      />
                    </label>
                    <datalist id="cash-types">
                      {[
                        "Wages",
                        "Feed",
                        "Seed",
                        "Transport",
                        "Utilities",
                        "Equipment",
                        "Produce sales",
                        "Other",
                      ].map((x) => (
                        <option key={x} value={x} />
                      ))}
                    </datalist>
                    <label>
                      Allocate to product
                      <select name="product">
                        <option value="">General farm</option>
                        {book.products.map((p) => (
                          <option key={p.code} value={p.code}>
                            {p.name}
                          </option>
                        ))}
                      </select>
                    </label>
                    {amount("Cash amount", "amount")}
                    <button>Record transaction</button>
                  </form>
                  <details>
                    <summary>Recent transactions · up to 100</summary>
                    {f.entries.map((x) => (
                      <p key={x.id}>
                        {x.day} · {x.category} · {x.product ?? "General farm"} ·{" "}
                        <strong>{money(x.amount)}</strong>
                      </p>
                    ))}
                    {!f.entries.length && <p>No cash recorded.</p>}
                  </details>
                </article>
              )}
              <article>
                <h3>Budget and cash flow</h3>
                {plan ? (
                  <>
                    <div className="stats">
                      <b>Planned closing {money(plan.projected)}</b>
                      <b>Recorded balance {money(plan.balance)}</b>
                      <b>
                        {plan.remaining < 0 ? "Over budget " : "Budget left "}
                        {money(Math.abs(plan.remaining))}
                      </b>
                    </div>
                    <p>
                      Planned closing uses the opening balance plus expected
                      receipts less planned expenses. Recorded balance uses
                      actual cash entries.
                    </p>
                  </>
                ) : (
                  <p>
                    Enter the opening balance and full-month estimates to plan
                    closing cash.
                  </p>
                )}
                <form
                  key={plan?.revision ?? 0}
                  className="grid"
                  onSubmit={submit("plan")}
                >
                  {amount("Opening balance", "opening", plan?.opening)}
                  {amount("Expected receipts", "expected", plan?.expected)}
                  {amount("Expense budget", "budget", plan?.budget)}
                  <button>Save monthly plan</button>
                </form>
              </article>
              <article>
                <h3>Production costs</h3>
                <p>
                  Assigned expenses divided by usable output for this month.
                  General expenses of {money(f.unassigned)} are excluded from
                  unit costs.
                </p>
                {f.costs.map((x) => (
                  <p key={x.name}>
                    <strong>{x.name}</strong> ·{" "}
                    {x.cost == null ? "No assigned costs" : money(x.cost)} ·{" "}
                    {x.units ?? 0} {x.unit} ·{" "}
                    {x.perUnit == null
                      ? "Unit cost unavailable"
                      : money(x.perUnit) + " per " + x.unit}
                  </p>
                ))}
                {!f.costs.length && <p>No assigned costs or output.</p>}
              </article>
              <article>
                <h3>Collected orders</h3>
                <p>
                  {money(f.collected)} in goods collected, including{" "}
                  {money(f.cooperative)} through cooperatives. Verify payment
                  before entering cash.
                </p>
              </article>
            </div>
          )}
          {book.groups.map((g) => (
            <article key={g.name}>
              <h3>Cooperative · {g.name}</h3>
              <p>
                {g.orders} collected seller orders · {money(g.gross)} across all
                members. This includes the host’s share. Member cashbooks remain
                private.
              </p>
            </article>
          ))}
        </>
      )}
    </fieldset>
  );
}
