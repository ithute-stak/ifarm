"use client";
import { FormEvent, useState, useEffect, useRef } from "react";
type Hours = { regular: number; overtime: number };
type Pay = {
  basis: string;
  rate: number;
  overtimeRate: number;
  base: number;
  extra: number;
  slip: string | null;
  issued: string | null;
  paid: string | null;
};
type Employee = Hours & {
  id: string;
  farm: string;
  number: string;
  name: string;
  job: string;
  start: string;
  end: string | null;
  kind: string;
  revision: number;
  locked: boolean;
  days: (Hours & { day: string })[];
  tasks: { id: string; title: string; due: string; done: boolean }[];
  pay: Pay | null;
};
type Book = {
  owner: boolean;
  month: string;
  today: string;
  last: string;
  farms: { id: string; name: string }[];
  staff: Employee[];
};
const money = (n: number) => "M" + (n / 100).toFixed(2);
const duration = (n: number) => Math.floor(n / 60) + "h " + (n % 60) + "m";
function rate(label: string, name: string) {
  return (
    <label>
      {label} (M)
      <input
        name={name}
        type="number"
        required
        min="0.01"
        max="10000000"
        step="0.01"
      />
    </label>
  );
}
function WageStatement({ e, b, farm }: { e: Employee; b: Book; farm: string }) {
  const p = e.pay!;
  return (
    <div className={p.slip ? "wageSlip" : ""}>
      <h3>{p.slip ? "iFarm · Gross payslip" : "Gross pay preview"}</h3>
      <p>
        <strong>
          {farm} · {e.name} ({e.number})
        </strong>
        <br />
        {e.job} · {e.kind} · {b.month} to {b.last}
      </p>
      <p>
        {duration(e.regular)} regular · {money(p.rate)} {p.basis}
        <br />
        {duration(e.overtime)} overtime · {money(p.overtimeRate)} per hour
      </p>
      <div className="stats">
        <b>Base {money(p.base)}</b>
        <b>Overtime {money(p.extra)}</b>
        <b>Gross {money(p.base + p.extra)}</b>
      </div>
      {p.slip && (
        <p>
          Slip {p.slip}
          <br />
          Issued{" "}
          {new Date(p.issued!).toLocaleDateString("en-GB", {
            timeZone: "Africa/Maseru",
          })}{" "}
          · {p.paid ? "Payment recorded " + p.paid : "Payment not recorded"}
        </p>
      )}
      <small>
        iFarm pilot · Gross amounts only. No tax, deductions or money transfers.
      </small>
    </div>
  );
}
export default function Workforce({
  api,
}: {
  api: (path: string, body?: object) => Promise<Book | { id: string }>;
}) {
  const [book, set] = useState<Book>(),
    [busy, lock] = useState(true),
    [msg, tell] = useState(""),
    [selected, pick] = useState(""),
    [period, choose] = useState(""),
    [day, date] = useState("");
  const retry = useRef({ key: "", data: "" });
  const e = book?.staff.find((x) => x.id === selected) ?? book?.staff[0],
    p = e?.pay;
  async function load(month: string, body?: object, form?: HTMLFormElement) {
    lock(true);
    tell("");
    let saved = false;
    try {
      if (body) {
        const data = JSON.stringify(body);
        if (data !== retry.current.data)
          retry.current = { key: crypto.randomUUID(), data };
        const result = await api("workforce", {
          ...body,
          request_id: retry.current.key,
        });
        if ("action" in body && body.action === "register" && "id" in result) {
          pick(result.id);
          date("");
        }
        saved = true;
        retry.current = { key: "", data: "" };
        form?.reset();
      }
      const b = await api(month ? "workforce/" + month + "-01" : "workforce");
      if ("staff" in b) {
        set(b);
        choose(b.month.slice(0, 7));
      }
      if (saved) tell("Workforce updated.");
    } catch (err) {
      set(undefined);
      tell(saved ? "Saved. Refresh workforce." : String(err));
    } finally {
      lock(false);
    }
  }
  useEffect(() => {
    void load("");
  }, []);
  function submit(action: string) {
    return (ev: FormEvent<HTMLFormElement>) => {
      ev.preventDefault();
      if (!book) return;
      const form = ev.currentTarget,
        f = new FormData(form),
        fields = Object.fromEntries(f);
      const minor = (key: string) => Math.round(Number(f.get(key)) * 100);
      if (action === "register") {
        void load(
          String(f.get("day")).slice(0, 7),
          {
            action,
            ...fields,
            end: f.get("end") || null,
            rate: minor("rate"),
            overtime_rate: minor("overtime_rate"),
          },
          form,
        );
        return;
      }
      if (!e) return;
      const values =
        action === "attendance"
          ? {
              ...fields,
              regular: Number(f.get("regular")),
              overtime: Number(f.get("overtime")),
              revision: e.revision,
            }
          : action === "issue" && p
            ? {
                day: book.month,
                revision: e.revision,
                gross: p.base + p.extra,
                confirmed: f.has("confirmed"),
              }
            : action === "paid" && p
              ? {
                  slip: p.slip,
                  day: f.get("day"),
                  confirmed: f.has("confirmed"),
                }
              : fields;
      void load(period, { action, employee: e.id, ...values }, form);
    };
  }
  if (!book)
    return (
      <article>
        <p role="status">{busy ? "Loading workforce…" : msg}</p>
        <button disabled={busy} onClick={() => load(period)}>
          Refresh workforce
        </button>
      </article>
    );
  const first = e && e.start > book.month ? e.start : book.month,
    last = e?.end && e.end < book.last ? e.end : book.last,
    through = last < book.today ? last : book.today;
  const current = day >= first && day <= through ? day : through,
    record = e?.days.find((x) => x.day === current);
  const farm = book.farms.find((x) => x.id === e?.farm)?.name ?? "";
  return (
    <fieldset className="livestock production" disabled={busy}>
      <div className="row">
        <h2>Farm workforce</h2>
        <button onClick={() => load(period)}>Refresh workforce</button>
      </div>
      <p role="status">{busy ? "Loading…" : msg}</p>
      <div className="grid">
        <label>
          Work month
          <input
            type="month"
            min="1900-01"
            max="9998-12"
            value={period}
            onChange={(ev) => {
              if (ev.target.value && ev.target.validity.valid) {
                date("");
                void load(ev.target.value);
              }
            }}
          />
        </label>
        {e && (
          <label>
            Employee
            <select
              value={e.id}
              onChange={(ev) => {
                pick(ev.target.value);
                date("");
              }}
            >
              {book.staff.map((x) => (
                <option key={x.id} value={x.id}>
                  {x.name} · {x.number}
                </option>
              ))}
            </select>
          </label>
        )}
      </div>
      {!book.farms.length ? (
        <p>Register a farm first.</p>
      ) : (
        book.owner && (
          <details>
            <summary>Register employee</summary>
            <p>
              Use fictional details. This contract does not create a login.
              Review the rates and dates before saving. Contract terms are fixed
              in this pilot.
            </p>
            <form className="grid" onSubmit={submit("register")}>
              <label>
                Employing farm
                <select name="farm">
                  {book.farms.map((x) => (
                    <option key={x.id} value={x.id}>
                      {x.name}
                    </option>
                  ))}
                </select>
              </label>
              <label>
                Staff number
                <input required name="number" maxLength={100} />
              </label>
              <label>
                Employee name
                <input required name="name" maxLength={100} />
              </label>
              <label>
                Job title
                <input required name="job" maxLength={100} />
              </label>
              <label>
                Contract type
                <select name="kind">
                  <option value="casual">Casual</option>
                  <option value="permanent">Permanent</option>
                </select>
              </label>
              <label>
                Contract start
                <input
                  required
                  name="day"
                  type="date"
                  min="1900-01-01"
                  max="9998-12-31"
                />
              </label>
              <label>
                Contract end (optional)
                <input name="end" type="date" max="9998-12-31" />
              </label>
              <label>
                Pay basis
                <select name="basis">
                  <option value="hourly">Hourly</option>
                  <option value="monthly">Monthly salary</option>
                </select>
              </label>
              {rate("Base rate", "rate")}
              {rate("Overtime hourly rate", "overtime_rate")}
              <button>Save contract</button>
            </form>
          </details>
        )
      )}
      {!e ? (
        <p>No contracts active this month.</p>
      ) : (
        <div key={e.id + period}>
          <article>
            <h3>
              {e.name} · {e.job}
            </h3>
            <p>
              {farm} · {e.kind} · {e.start} to {e.end ?? "open end"}
            </p>
            <h3>Attendance</h3>
            <p>
              {e.days.length} days logged · {duration(e.regular)} regular ·{" "}
              {duration(e.overtime)} overtime
            </p>
            {e.locked ? (
              <p>Attendance locked for this payslip.</p>
            ) : (
              first <= through && (
                <form className="grid" onSubmit={submit("attendance")}>
                  <label>
                    Work date
                    <input
                      type="date"
                      name="day"
                      required
                      min={first}
                      max={through}
                      value={current}
                      onChange={(ev) => date(ev.target.value)}
                    />
                  </label>
                  <label>
                    Regular minutes
                    <input
                      key={current + e.revision + "r"}
                      name="regular"
                      type="number"
                      min="0"
                      max="1440"
                      defaultValue={record?.regular ?? 0}
                      required
                    />
                  </label>
                  <label>
                    Overtime minutes
                    <input
                      key={current + e.revision + "o"}
                      name="overtime"
                      type="number"
                      min="0"
                      max="1440"
                      defaultValue={record?.overtime ?? 0}
                      required
                    />
                  </label>
                  <button>
                    {record ? "Update attendance" : "Save attendance"}
                  </button>
                </form>
              )
            )}
            {e.days.map((x) => (
              <p key={x.day}>
                {x.day} · {duration(x.regular)} + {duration(x.overtime)}{" "}
                overtime
              </p>
            ))}
          </article>
          <article>
            <h3>
              Tasks · {e.tasks.filter((t) => t.done).length} of {e.tasks.length}{" "}
              complete
            </h3>
            <form className="grid" onSubmit={submit("assign")}>
              <label>
                Task description
                <input required name="title" maxLength={100} />
              </label>
              <label>
                Task due
                <input type="date" required name="day" min={first} max={last} />
              </label>
              <button>Assign task</button>
            </form>
            {e.tasks.map((t) => (
              <div key={t.id} className="row">
                <span>
                  {t.title} · {t.due}
                </span>
                {t.done ? (
                  <strong>Completed</strong>
                ) : (
                  <>
                    <strong>{t.due < book.today ? "Overdue" : "Open"}</strong>
                    <button
                      onClick={() =>
                        load(period, {
                          action: "complete",
                          employee: e.id,
                          task: t.id,
                        })
                      }
                    >
                      Complete task
                    </button>
                  </>
                )}
              </div>
            ))}
          </article>
          {p && (
            <article>
              <WageStatement e={e} b={book} farm={farm} />
              {p.slip ? (
                <>
                  <button onClick={() => window.print()}>Print payslip</button>
                  {!p.paid && (
                    <form className="grid" onSubmit={submit("paid")}>
                      <label>
                        Payment day
                        <input
                          required
                          type="date"
                          name="day"
                          max={book.today}
                          defaultValue={book.today}
                        />
                      </label>
                      <label>
                        <input
                          name="confirmed"
                          type="checkbox"
                          style={{ width: "auto" }}
                          required
                        />
                        I paid the full gross amount outside iFarm and have not
                        recorded it in Accounting.
                      </label>
                      <button>Post wages to cashbook</button>
                    </form>
                  )}
                </>
              ) : (
                <>
                  {p.basis === "monthly" && (
                    <p>
                      Monthly salary is prorated by calendar days under
                      contract, independent of hours logged.
                    </p>
                  )}
                  {book.last >= book.today ? (
                    <p>Issue after month end.</p>
                  ) : p.base + p.extra > 0 ? (
                    <form key={e.revision} onSubmit={submit("issue")}>
                      <label>
                        <input
                          type="checkbox"
                          style={{ width: "auto" }}
                          name="confirmed"
                          required
                        />
                        I reviewed the hours and gross amount. Issuing this slip
                        locks the month for this employee.
                      </label>
                      <button>Issue payslip</button>
                    </form>
                  ) : (
                    <p>No gross pay to issue.</p>
                  )}
                </>
              )}
            </article>
          )}
        </div>
      )}
    </fieldset>
  );
}
