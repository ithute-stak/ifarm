"use client";
import { FormEvent, useEffect, useRef, useState } from "react";
type Result = {
  version: number;
  method: string;
  day: string;
  values: { ph: number; organic_matter?: number; conductivity?: number };
  advice: null | { text: string; review: string; superseded: boolean };
};
type Ticket = {
  id: string;
  reference: string;
  view: "farm" | "lab" | "adviser";
  field: string | null;
  revision: number | null;
  lab: string;
  adviser: string;
  expires: string;
  withdrawn: boolean;
  active: boolean;
  collected: string | null;
  received: string | null;
  reports: Result[];
};
type Book = {
  today: string;
  owner: boolean;
  role: string | null;
  fields: { id: string; name: string; site: string; revision: number }[];
  providers: { id: string; name: string; role: string }[];
  cases: Ticket[];
};
function stamp(s: string) {
  return new Date(s).toLocaleString("en-GB", { timeZone: "Africa/Maseru" });
}
function resultCard(r: Result) {
  return (
    <div key={r.version}>
      <h3>
        Report v{r.version} · {r.day}
      </h3>
      <p>{r.method}</p>
      <div className="stats">
        <b>pH {r.values.ph}</b>
        {r.values.organic_matter !== undefined && (
          <b>Organic matter {r.values.organic_matter}%</b>
        )}
        {r.values.conductivity !== undefined && (
          <b>Conductivity {r.values.conductivity} dS/m</b>
        )}
      </div>
      {r.advice && (
        <>
          <small>
            {r.advice.superseded ? "Superseded advice" : "Adviser feedback"} ·
            Review {r.advice.review}
          </small>
          <p>{r.advice.text}</p>
        </>
      )}
    </div>
  );
}
export default function Labs({
  api,
}: {
  api: (path: string, body?: object) => Promise<Book | { sample: string }>;
}) {
  const [book, set] = useState<Book>(),
    [busy, lock] = useState(true),
    [message, tell] = useState("");
  const retry = useRef({ data: "", key: "" });
  async function load(body?: object, form?: HTMLFormElement) {
    lock(true);
    tell("");
    let saved = false;
    try {
      if (body) {
        const data = JSON.stringify(body);
        if (retry.current.data !== data)
          retry.current = { data, key: crypto.randomUUID() };
        await api("labs", { ...body, request_id: retry.current.key });
        retry.current = { data: "", key: "" };
        saved = true;
        form?.reset();
      }
      const result = await api("labs");
      if ("cases" in result) set(result);
      if (saved) tell("Saved.");
    } catch (e) {
      set(undefined);
      tell(saved ? "Saved. Refresh soil tests." : String(e));
    } finally {
      lock(false);
    }
  }
  useEffect(() => {
    void load();
  }, []);
  function submit(action: string, extra: object = {}) {
    return (e: FormEvent<HTMLFormElement>) => {
      e.preventDefault();
      const form = e.currentTarget;
      const values: Record<string, unknown> = { action, ...extra };
      for (const [name, v] of new FormData(form))
        if (v !== "") values[name] = name === "consent" ? true : v;
      if (action === "request")
        values.revision = book?.fields.find(
          (f) => f.id === values.field,
        )?.revision;
      void load(values, form);
    };
  }
  const ready = ["lab", "adviser"].every((r) =>
    book?.providers.some((p) => p.role === r),
  );
  return (
    <fieldset disabled={busy} className="livestock production">
      <article>
        <span>Field research · Pilot</span>
        <h2>Soil tests</h2>
        <p>Use fictional records only. Times are shown in Lesotho time.</p>
        <button onClick={() => load()}>Refresh soil tests</button>
      </article>
      <p role="status">{busy ? "Updating…" : message}</p>
      {book?.owner && (
        <article>
          <h3>Request a soil test</h3>
          {!book.fields.length ? (
            <p>Add a field in Land first.</p>
          ) : !ready ? (
            <p>
              A pilot operator needs to enrol a laboratory and a separate
              adviser before you can request a test.
            </p>
          ) : (
            <form onSubmit={submit("request")}>
              <div className="grid">
                <label>
                  Farm field
                  <select name="field" required defaultValue="">
                    <option value="">Select field</option>
                    {book.fields.map((f) => (
                      <option key={f.id} value={f.id}>
                        {f.name} · {f.site} · v{f.revision}
                      </option>
                    ))}
                  </select>
                </label>
                {["lab", "adviser"].map((r) => (
                  <label key={r}>
                    {r === "lab" ? "Laboratory" : "Field adviser"}
                    <select name={r} required defaultValue="">
                      <option value="">Choose provider</option>
                      {book.providers
                        .filter((p) => p.role === r)
                        .map((p) => (
                          <option key={p.id} value={p.id}>
                            {p.name}
                          </option>
                        ))}
                    </select>
                  </label>
                ))}
              </div>
              <p>
                The selected providers see the sample reference, dates, provider
                names and reports. Your field name and coordinates stay private.
                The adviser gains access after the first report.
              </p>
              <label>
                <input required type="checkbox" name="consent" />I agree to
                share this sample with both providers for up to 30 days.
              </label>
              <div className="row">
                <button>Request test</button>
              </div>
            </form>
          )}
        </article>
      )}
      {book && !book.cases.length && (
        <article>
          {book.owner
            ? "No soil requests yet."
            : book.role
              ? "No assigned samples yet."
              : "Only enrolled labs and advisers receive requests in this workspace."}
        </article>
      )}
      {book?.cases.map((c) => {
        const latest = c.reports[0],
          farm = c.view === "farm",
          lab = c.view === "lab";
        const state = c.withdrawn
          ? "Consent withdrawn"
          : !c.active
            ? "Sharing inactive"
            : latest
              ? latest.advice
                ? "Reviewed"
                : lab
                  ? "Reported"
                  : "Awaiting advice"
              : c.received
                ? "Received"
                : c.collected
                  ? "Collected"
                  : "Requested";
        return (
          <article key={c.id}>
            <span>{state}</span>
            {farm && (
              <h3>
                {c.field} · field version {c.revision}
              </h3>
            )}
            <b>{c.reference}</b>
            <p>
              {c.lab} · {c.adviser}
            </p>
            {c.collected && <small>Collected {stamp(c.collected)}</small>}
            {c.received && <small>Received {stamp(c.received)}</small>}
            {c.active && <small>Shared until {stamp(c.expires)}</small>}
            {latest && <div className="row">{resultCard(latest)}</div>}
            {c.reports.length > 1 && (
              <details>
                <summary>Earlier reports ({c.reports.length - 1})</summary>
                {c.reports.slice(1).map(resultCard)}
              </details>
            )}
            {farm && (
              <div className="row">
                {c.active && !c.collected && (
                  <button
                    onClick={() => load({ action: "collect", sample: c.id })}
                  >
                    Mark collected
                  </button>
                )}
                {!c.withdrawn && (
                  <button
                    onClick={() => {
                      if (
                        confirm(
                          "End access for both providers? Existing reports stay in your workspace.",
                        )
                      )
                        void load({ action: "withdraw", sample: c.id });
                    }}
                  >
                    Withdraw sample consent
                  </button>
                )}
              </div>
            )}
            {lab && c.collected && !c.received && (
              <div className="row">
                <button
                  onClick={() => load({ action: "receive", sample: c.id })}
                >
                  Confirm receipt
                </button>
              </div>
            )}
            {lab && c.received && (
              <details key={latest?.version || 0}>
                <summary>
                  {latest
                    ? "Submit corrected report"
                    : "Record laboratory results"}
                </summary>
                <p>
                  Each report replaces the current results and supersedes
                  earlier advice. Enter a complete report without personal
                  details.
                </p>
                <form
                  className="grid"
                  onSubmit={submit("report", {
                    sample: c.id,
                    version: latest?.version ?? 0,
                  })}
                >
                  <label>
                    Method reference
                    <input name="method" maxLength={100} required />
                  </label>
                  <label>
                    Reported pH
                    <input
                      name="ph"
                      type="number"
                      min="0"
                      max="14"
                      step="any"
                      required
                    />
                  </label>
                  <label>
                    Organic matter (%)
                    <input
                      name="organic_matter"
                      type="number"
                      min="0"
                      max="100"
                      step="any"
                    />
                  </label>
                  <label>
                    Conductivity (dS/m)
                    <input
                      name="conductivity"
                      type="number"
                      min="0"
                      max="100000"
                      step="any"
                    />
                  </label>
                  <button>Submit report</button>
                </form>
              </details>
            )}
            {c.view === "adviser" && latest && !latest.advice && (
              <form
                key={latest.version}
                className="grid"
                onSubmit={submit("advise", {
                  sample: c.id,
                  version: latest.version,
                })}
              >
                <label>
                  Feedback for farmer
                  <input name="summary" maxLength={500} required />
                </label>
                <label>
                  Review on
                  <input type="date" name="review" min={book.today} required />
                </label>
                <button>Send advice</button>
              </form>
            )}
          </article>
        );
      })}
    </fieldset>
  );
}
