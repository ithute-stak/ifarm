"use client";
import { useEffect, useState } from "react";
type Product = { product: string; unit: string };
type Week = Product & {
  start: string;
  days: number;
  gross: number;
  usable: number;
  rejected: number;
};
type Report = {
  today: string;
  can_edit: boolean;
  revision: number;
  until: string | null;
  weeks: Week[];
  outlook: (Product & {
    group: string;
    site: string;
    days: number;
    estimate: number | null;
  })[];
  crops: (Product & {
    field: string;
    start: string;
    end: string;
    amount: number;
  })[];
  districts: (Product & {
    district: string;
    start: string;
    usable: number;
    contributors: number;
    method: string;
  })[];
};
const number = (n: number) =>
  n.toLocaleString("en-LS", { maximumFractionDigits: 4 });
function day(base: string, offset: number) {
  const t = new Date(base + "T00:00:00Z");
  t.setUTCDate(t.getUTCDate() + offset);
  return t.toISOString().slice(0, 10);
}
export default function Insights({
  api,
}: {
  api: (path: string, body?: object) => Promise<Report | { revision: number }>;
}) {
  const [report, set] = useState<Report>(),
    [busy, lock] = useState(true),
    [error, warn] = useState("");
  async function load(choice?: boolean) {
    lock(true);
    warn("");
    try {
      if (choice !== undefined && report)
        await api("insights/consent", {
          opt_in: choice,
          revision: report.revision,
        });
      const data = await api("insights");
      if ("today" in data) set(data);
    } catch (e) {
      set(undefined);
      warn(String(e));
    } finally {
      lock(false);
    }
  }
  useEffect(() => {
    void load();
  }, []);
  const r = report;
  return (
    <fieldset className="production" disabled={busy}>
      <article>
        <span>Insights · Lesotho</span>
        <h2>Production and forecasts</h2>
        <p>
          Farm records are private by default. Estimates don’t change the stock
          available to buyers.
        </p>
        <button onClick={() => load()}>Refresh insights</button>
      </article>
      {busy && <p role="status">Updating…</p>}
      {error && <p role="alert">{error}</p>}
      {r && (
        <>
          <h2>Next seven days</h2>
          <p>
            {r.today} – {day(r.today, 6)} · Each estimate repeats the usable
            output from the previous seven complete days.
          </p>
          <div className="metricGrid">
            {r.outlook.map((x, i) => (
              <article key={i}>
                <span>
                  {x.product} · {x.site}
                </span>
                <h3>{x.group}</h3>
                <h2>
                  {x.estimate === null
                    ? "No estimate"
                    : number(x.estimate) + " " + x.unit}
                </h2>
                <small>
                  {x.days} of 7 days recorded
                  {x.days === 7 && x.estimate === null
                    ? " · No animals remaining"
                    : ""}
                </small>
              </article>
            ))}
          </div>
          {!r.outlook.length && (
            <article>
              Register a chicken flock or cattle herd in Production to start a
              forecast.
            </article>
          )}
          <article>
            <h3>Farmer crop estimates</h3>
            {!r.crops.length && (
              <p>No upcoming estimates for unharvested crops.</p>
            )}
            {r.crops.map((x, i) => (
              <p key={i}>
                <b>
                  {x.product} · {x.field}
                </b>{" "}
                · {number(x.amount)} {x.unit}
                <small>
                  {x.start} – {x.end}
                </small>
              </p>
            ))}
          </article>
          <h2>Last 28 complete days</h2>
          <p>
            Bars compare usable output for the same product. Missing reports
            leave gaps. A recorded zero counts as a day.
          </p>
          {!r.weeks.length && (
            <article>No production recorded for this period.</article>
          )}
          {Array.from(new Set(r.weeks.map((x) => x.product))).map((product) => {
            const rows = r.weeks.filter((w) => w.product === product);
            const peak = Math.max(...rows.map((w) => w.usable)) || 1;
            return (
              <article key={product}>
                <h3>{product}</h3>
                {[4, 3, 2, 1].map((i) => {
                  const start = day(r.today, -7 * i),
                    w = rows.find((x) => x.start === start);
                  return (
                    <div key={i}>
                      <small>
                        {start} – {day(start, 6)}
                      </small>
                      {w ? (
                        <>
                          <b>
                            {number(w.usable)} {w.unit} usable
                          </b>{" "}
                          · {w.days} days reported
                          <meter
                            aria-label={product + " usable from " + start}
                            min={0}
                            max={peak}
                            value={w.usable}
                          />
                          <p>
                            {number(w.gross)} gross · {number(w.rejected)}{" "}
                            rejected
                          </p>
                        </>
                      ) : (
                        <p>No records</p>
                      )}
                    </div>
                  );
                })}
              </article>
            );
          })}
          <article>
            <span>Research Information Tank · Pilot</span>
            <h2>District production reports</h2>
            <p>
              These reviewed totals cover participating workspaces only. Each
              report needs at least five contributors and no single share above
              40%.
            </p>
            {!r.districts.length && <p>No reviewed totals available.</p>}
            {r.districts.map((x, i) => (
              <p key={i}>
                <b>
                  {x.district} · {x.product}
                </b>{" "}
                · {number(x.usable)} {x.unit} usable
                <small>
                  {x.start} – {day(x.start, 6)} · {x.contributors} workspaces ·{" "}
                  {x.method}
                </small>
              </p>
            ))}
          </article>
          <article>
            <h3>Research participation</h3>
            <p>
              Joining lets the iFarm research pilot include this workspace’s
              usable production by district and product for the last completed
              Monday–Sunday week, including records from before you joined.
              Owners and managers see only reviewed district totals. Farm names,
              locations within a district and individual records stay private.
            </p>
            <p>
              Consent lasts up to 90 days. Withdrawal hides affected reports on
              refresh. It cannot recall copies already seen.
            </p>
            {r.until ? (
              <>
                <p>
                  Sharing until{" "}
                  {new Date(r.until).toLocaleDateString("en-GB", {
                    timeZone: "Africa/Maseru",
                  })}
                </p>
                {r.can_edit && (
                  <button onClick={() => load(false)}>
                    Withdraw research consent
                  </button>
                )}
              </>
            ) : (
              <>
                <p>Research sharing is off.</p>
                {r.can_edit && (
                  <form
                    onSubmit={(e) => {
                      e.preventDefault();
                      void load(true);
                    }}
                  >
                    <label>
                      <input type="checkbox" required />I agree to include this
                      workspace in the district production pilot.
                    </label>
                    <div className="row">
                      <button>Join research pilot</button>
                    </div>
                  </form>
                )}
              </>
            )}
            {!r.can_edit && (
              <small>Only a workspace owner can change participation.</small>
            )}
          </article>
        </>
      )}
    </fieldset>
  );
}
