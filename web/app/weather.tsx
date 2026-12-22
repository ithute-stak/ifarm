"use client";
import { FormEvent, useState, useEffect } from "react";
type Day = {
  id: string;
  day: string;
  source: string;
  saved: string;
  low: number;
  high: number;
  precipitation: number;
  wind: number;
  stale: boolean;
  alerts: string[];
  seen: boolean;
};
type Site = {
  id: string;
  name: string;
  revision: number;
  limits: { cold: number; heat: number; wet: number; wind: number };
  days: Day[];
  harvests: { crop: string; field: string; start: string; end: string }[];
};
type Book = { today: string; edit: boolean; online: boolean; sites: Site[] };
function dateAt(base: string, n: number) {
  const d = new Date(base + "T00:00:00Z");
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}
function label(d: string) {
  return new Date(d + "T00:00:00Z").toLocaleDateString("en-GB", {
    weekday: "short",
    month: "short",
    day: "numeric",
    timeZone: "UTC",
  });
}
function field(
  name: string,
  title: string,
  min: number,
  max: number,
  value?: number,
) {
  return (
    <label>
      {title}
      <input
        type="number"
        step="any"
        required
        name={name}
        min={min}
        max={max}
        defaultValue={value}
      />
    </label>
  );
}
export default function Weather({
  api,
}: {
  api: (path: string, body?: object) => Promise<Book | { revision: number }>;
}) {
  const [book, set] = useState<Book>(),
    [selected, pick] = useState(""),
    [busy, lock] = useState(true),
    [message, tell] = useState("");
  const s = book?.sites.find((x) => x.id === selected) ?? book?.sites[0];
  async function load(body?: object) {
    lock(true);
    tell("");
    let saved = false;
    try {
      if (body && s) {
        await api("weather", { site: s.id, revision: s.revision, ...body });
        saved = true;
      }
      const result = await api("weather");
      if ("sites" in result) set(result);
      if (saved) tell("Saved.");
    } catch (e) {
      set(undefined);
      tell(saved ? "Saved. Reload the outlook." : String(e));
    } finally {
      lock(false);
    }
  }
  useEffect(() => {
    void load();
  }, []);
  function submit(action: string) {
    return (e: FormEvent<HTMLFormElement>) => {
      e.preventDefault();
      const data: Record<string, unknown> = {};
      for (const [k, v] of new FormData(e.currentTarget))
        data[k] = k === "day" ? v : k === "consent" ? true : Number(v);
      void load(
        action === "manual" ? { action, forecast: data } : { action, ...data },
      );
    };
  }
  const fresh = s?.days.filter((d) => !d.stale) ?? [];
  const flagged = fresh.filter((d) => d.alerts.length > 0);
  const unread = flagged.filter((d) => !d.seen);
  return (
    <fieldset disabled={busy} className="livestock production weather">
      <article>
        <span>Weather · Pilot</span>
        <h2>Seven-day farm outlook</h2>
        <p>
          Dates follow Lesotho time. Alerts compare forecasts with your site's
          limits. These are planning reminders. Check official warnings
          separately.
        </p>
        <button onClick={() => load()}>Reload outlook</button>
        {book && s && (
          <div className="grid">
            <label>
              Weather site
              <select
                value={s.id}
                onChange={(e) => {
                  pick(e.target.value);
                  tell("");
                }}
              >
                {book.sites.map((t) => (
                  <option key={t.id} value={t.id}>
                    {t.name}
                  </option>
                ))}
              </select>
            </label>
          </div>
        )}
        {book && !s && <p>No farm site available in this workspace.</p>}
      </article>
      <p role="status">{busy ? "Updating…" : message}</p>
      {book && s && (
        <div key={s.id + "-" + s.revision}>
          <div className="metricGrid">
            <article>
              <span>Fresh forecasts</span>
              <h2>{fresh.length} of 7 days</h2>
              <small>
                {book.today} – {dateAt(book.today, 6)}
              </small>
            </article>
            <article>
              <span>Days over a limit</span>
              <h2>{flagged.length}</h2>
              <small>{unread.length} unread</small>
            </article>
            <article>
              <span>Precipitation</span>
              <h2>
                {fresh.length
                  ? Number(
                      fresh
                        .reduce((sum, d) => sum + d.precipitation, 0)
                        .toFixed(2),
                    ) + " mm"
                  : "No data"}
              </h2>
              <small>Sum for fresh days only</small>
            </article>
          </div>
          <article>
            <h3>Site limits</h3>
            <p>
              Low ≤ {s.limits.cold}°C · High ≥ {s.limits.heat}°C · Precipitation
              ≥ {s.limits.wet} mm · Wind ≥ {s.limits.wind} km/h
            </p>
            {book.edit && (
              <>
                <details>
                  <summary>Change alert limits</summary>
                  <form className="grid" onSubmit={submit("limits")}>
                    {field("cold", "Low alert (°C)", -90, 65, s.limits.cold)}
                    {field("heat", "High alert (°C)", -90, 65, s.limits.heat)}
                    {field(
                      "wet",
                      "Precipitation alert (mm)",
                      0.01,
                      3000,
                      s.limits.wet,
                    )}
                    {field(
                      "wind",
                      "Wind alert (km/h)",
                      0.01,
                      600,
                      s.limits.wind,
                    )}
                    <button>Save limits</button>
                  </form>
                </details>
                <details>
                  <summary>Enter a daily forecast</summary>
                  <p>
                    Use sample values. Saving replaces the displayed forecast
                    for this day.
                  </p>
                  <form className="grid" onSubmit={submit("manual")}>
                    <label>
                      Forecast date
                      <input
                        type="date"
                        name="day"
                        required
                        min={book.today}
                        max={dateAt(book.today, 6)}
                        defaultValue={book.today}
                      />
                    </label>
                    {field("low", "Minimum (°C)", -90, 65)}
                    {field("high", "Maximum (°C)", -90, 65)}
                    {field(
                      "precipitation",
                      "Daily precipitation (mm)",
                      0,
                      3000,
                    )}
                    {field("wind", "Maximum wind (km/h)", 0, 600)}
                    <button>Save forecast</button>
                  </form>
                </details>
              </>
            )}
            {book.online && (
              <details>
                <summary>Get forecasts from Open-Meteo</summary>
                <p>
                  Replaces all seven days, including manual entries. Only the
                  owner can request this update, once per 30 minutes after a
                  successful import.
                </p>
                <form onSubmit={submit("refresh")}>
                  <label>
                    <input name="consent" required type="checkbox" />
                    Share this site's latitude and longitude rounded to one
                    decimal place with Open-Meteo for this request.
                  </label>
                  <button>Import seven days</button>
                </form>
              </details>
            )}
          </article>
          <h2>Harvest plans</h2>
          {!s.harvests.length && (
            <article>No unharvested crop plans overlap this week.</article>
          )}
          {s.harvests.map((h, i) => {
            const overlap = fresh.filter(
              (d) => d.day >= h.start && d.day <= h.end,
            );
            const dates = overlap.filter((d) => d.alerts.length);
            return (
              <article key={i}>
                <span>
                  {h.crop} · {h.field}
                </span>
                <b>
                  {h.start} – {h.end}
                </b>
                <small>Fresh forecasts in this window · {overlap.length}</small>
                {dates.map((d) => (
                  <p key={d.id}>
                    {label(d.day)} · {d.alerts.join(", ")}
                  </p>
                ))}
              </article>
            );
          })}
          <h2>Daily forecasts</h2>
          <div className="weatherDays">
            {Array.from({ length: 7 }, (_, i) => {
              const date = dateAt(book.today, i),
                d = s.days.find((x) => x.day === date);
              return (
                <article
                  key={date}
                  className={d && !d.stale && d.alerts.length ? "flagged" : ""}
                >
                  <span>{label(date)}</span>
                  {!d ? (
                    <p>No forecast</p>
                  ) : (
                    <>
                      <h3>
                        {d.low}°C – {d.high}°C
                      </h3>
                      <p>
                        {d.precipitation} mm · {d.wind} km/h wind
                      </p>
                      {d.stale ? (
                        <b>Outdated · over 24 hours old</b>
                      ) : d.alerts.length > 0 ? (
                        <>
                          <b>{d.alerts.join(" · ")}</b>
                          {d.seen ? (
                            <small>Read by you</small>
                          ) : (
                            <div className="row">
                              <button
                                onClick={() =>
                                  load({ action: "seen", forecast: d.id })
                                }
                              >
                                Mark alert read
                              </button>
                            </div>
                          )}
                        </>
                      ) : (
                        <small>Within configured limits</small>
                      )}
                      <small>
                        {d.source === "Open-Meteo" ? (
                          <a
                            href="https://open-meteo.com/"
                            target="_blank"
                            rel="noreferrer"
                          >
                            Weather data by Open-Meteo
                          </a>
                        ) : (
                          "Manual"
                        )}{" "}
                        · Saved{" "}
                        {new Date(d.saved).toLocaleString("en-GB", {
                          timeZone: "Africa/Maseru",
                        })}
                      </small>
                    </>
                  )}
                </article>
              );
            })}
          </div>
        </div>
      )}
    </fieldset>
  );
}
