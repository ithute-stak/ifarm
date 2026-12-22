"use client";
import { FormEvent, useEffect, useRef, useState } from "react";
import { Inventory, Dispensing, type Pharmacy } from "./pharmacy";
type Entry = { id: string; name: string; species: string };
type Book = {
  today: string;
  animals: { id: string; number: string; species: string; tag: string }[];
  applications: (Entry & { verified: boolean; until: string })[];
  vets: (Entry & { district: string })[];
  inbox: { id: string; species: string; priority: string; notes: string }[];
  cases: {
    id: string;
    number: string;
    provider: string;
    priority: string;
    notes: string;
    expires: string;
    status: string;
    assessment: string | null;
  }[];
  records: {
    number: string;
    kind: string;
    notes: string;
    day: string;
    due: string | null;
  }[];
};
export default function Health({
  api,
  districts,
}: {
  api: (
    path: string,
    body?: object,
  ) => Promise<Book | Pharmacy | { id: string }>;
  districts: string[];
}) {
  const [stock, inventory] = useState<Pharmacy>();
  const [book, set] = useState<Book>(),
    [busy, lock] = useState(true),
    [message, tell] = useState("");
  const [animal, choose] = useState(""),
    [district, locate] = useState("");
  const retry = useRef({ data: "", key: "" });
  async function load(body?: object, form?: HTMLFormElement) {
    lock(true);
    tell("");
    let saved = false;
    try {
      if (body) {
        const data = JSON.stringify(body);
        if (data !== retry.current.data)
          retry.current = { data, key: crypto.randomUUID() };
        await api(
          "action" in body &&
            [
              "receive",
              "quarantine",
              "authorise",
              "dispense",
              "cancel",
            ].includes(String(body.action))
            ? "pharmacy"
            : "health",
          { ...body, request_id: retry.current.key },
        );
        saved = true;
        retry.current = { data: "", key: "" };
        form?.reset();
      }
      const result = await api("health");
      if ("inbox" in result) {
        const ledger = await api("pharmacy");
        if ("enabled" in ledger) inventory(ledger);
        set(result);
      }
      if (saved) tell("Saved.");
    } catch (e) {
      set(undefined);
      tell(saved ? "Saved. Refresh health records." : String(e));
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
      const data: Record<string, unknown> = { action, ...extra };
      for (const [k, v] of new FormData(form))
        if (v !== "")
          data[k] = k === "consent" ? true : k === "packs" ? Number(v) : v;
      void load(data, form);
    };
  }
  const selected =
    book?.animals.find((a) => a.id === animal) ?? book?.animals[0];
  const vets =
    book?.vets.filter(
      (v) =>
        v.species === selected?.species &&
        (!district || district === v.district),
    ) ?? [];
  const dates =
    book?.records
      .filter((r) => r.due)
      .sort((a, b) => a.due!.localeCompare(b.due!)) ?? [];
  return (
    <fieldset disabled={busy} className="livestock production">
      <article>
        <span>Animal health · Pilot</span>
        <h2>Veterinary care</h2>
        <p>
          Use sample data only. This inbox is a simulation. It cannot provide
          emergency help or prescribe medication.
        </p>
        <button onClick={() => load()}>Refresh health records</button>
      </article>
      <p role="status">{busy ? "Updating…" : message}</p>
      {book && (
        <>
          {dates.length > 0 && (
            <article>
              <h3>Follow-up schedule</h3>
              <small>
                Dates recorded by providers. Check later visits before acting on
                an earlier date.
              </small>
              {dates.map((r, i) => (
                <p key={i}>
                  <strong>
                    {r.due! < book.today
                      ? "Past date"
                      : r.due === book.today
                        ? "Today"
                        : "Upcoming"}{" "}
                    · {r.due}
                  </strong>{" "}
                  · {r.kind} · {r.notes}
                  <br />
                  <small>{r.number}</small>
                </p>
              ))}
            </article>
          )}
          <article>
            <h3>Find a veterinarian</h3>
            {!selected ? (
              <p>
                Register an animal in Livestock or complete a transfer first.
              </p>
            ) : (
              <>
                <div className="grid">
                  <label>
                    Animal passport
                    <select
                      value={selected.id}
                      onChange={(e) => choose(e.target.value)}
                    >
                      {book.animals.map((a) => (
                        <option value={a.id} key={a.id}>
                          {a.tag} · {a.species} · {a.number.slice(-6)}
                        </option>
                      ))}
                    </select>
                  </label>
                  <label>
                    Service district
                    <select
                      value={district}
                      onChange={(e) => locate(e.target.value)}
                    >
                      <option value="">All districts</option>
                      {districts.map((s) => (
                        <option key={s}>{s}</option>
                      ))}
                    </select>
                  </label>
                </div>
                {!vets.length ? (
                  <p>No verified provider matches this animal and district.</p>
                ) : (
                  <form
                    key={selected.id + district}
                    onSubmit={submit("refer", { animal: selected.id })}
                  >
                    <div className="grid">
                      <label>
                        Verified provider
                        <select name="provider" required defaultValue="">
                          <option value="">Select a practice</option>
                          {vets.map((v) => (
                            <option value={v.id} key={v.id}>
                              {v.name} · {v.district} · {v.species}
                            </option>
                          ))}
                        </select>
                      </label>
                      <label>
                        Farmer priority
                        <select name="priority">
                          <option>routine</option>
                          <option>urgent</option>
                        </select>
                      </label>
                    </div>
                    <p>
                      <label>
                        Symptoms and when they started
                        <input
                          name="notes"
                          required
                          maxLength={500}
                          placeholder="Describe what you observed. Leave out contact details."
                        />
                      </label>
                    </p>
                    <label>
                      <input name="consent" required type="checkbox" />I agree
                      to share this animal’s species, symptoms and priority with
                      the selected provider for up to seven days.
                    </label>
                    <div className="row">
                      <button>Send referral</button>
                    </div>
                  </form>
                )}
              </>
            )}
          </article>
          {book.cases.length > 0 && <h2>My referrals</h2>}
          {book.cases.map((c) => (
            <article key={c.id}>
              <span>
                {c.status} · {c.priority}
              </span>
              <h3>{c.provider}</h3>
              <small>{c.number}</small>
              <p>{c.notes}</p>
              {c.assessment && (
                <p>
                  <b>Private assessment</b> · {c.assessment}
                </p>
              )}
              {c.status === "Shared" && (
                <p>Access ends {new Date(c.expires).toLocaleString()}</p>
              )}
              {["Shared", "Inactive"].includes(c.status) && (
                <button
                  onClick={() => load({ action: "withdraw", referral: c.id })}
                >
                  Withdraw consent
                </button>
              )}
            </article>
          ))}
          {book.records.length > 0 && (
            <article>
              <h3>Passport health history</h3>
              {book.records.map((r, i) => (
                <p key={i}>
                  <b>
                    {r.day} · {r.kind}
                  </b>{" "}
                  · {r.notes}
                  <br />
                  <small>{r.number}</small>
                </p>
              ))}
            </article>
          )}
          {stock?.enabled && <Inventory stock={stock} submit={submit} />}
          {!!book.inbox.length && <h2>Provider inbox</h2>}
          {book.inbox.map((c) => (
            <article key={c.id}>
              <span>
                {c.priority} · {c.species}
              </span>
              <p>{c.notes}</p>
              <p>
                Recording a vaccination or treatment blocks sales and cancels
                pending transfers until review.
              </p>
              {stock?.enabled && (
                <Dispensing stock={stock} referral={c.id} submit={submit} />
              )}
              {!(
                stock?.enabled && stock.orders.some((q) => q.referral === c.id)
              ) && (
                <form onSubmit={submit("review", { referral: c.id })}>
                  <label>
                    Private assessment for the referring workspace
                    <input name="assessment" required maxLength={500} />
                  </label>
                  <div className="grid">
                    <label>
                      Visit type
                      <select name="kind">
                        <option>examination</option>
                        <option>vaccination</option>
                        <option>treatment</option>
                      </select>
                    </label>
                    <label>
                      Visit date
                      <input
                        required
                        name="day"
                        type="date"
                        max={book.today}
                        defaultValue={book.today}
                      />
                    </label>
                    <label>
                      Follow-up date (optional)
                      <input type="date" name="due" />
                    </label>
                  </div>
                  <p>
                    <label>
                      Passport entry shared with future owners
                      <input
                        name="record"
                        required
                        maxLength={500}
                        placeholder="Sample procedure or product and batch. No personal details."
                      />
                    </label>
                  </p>
                  <button>Save visit and close referral</button>
                </form>
              )}
            </article>
          ))}
          <article>
            <details>
              <summary>Register as a veterinary provider</summary>
              <p>
                Apply from your own workspace. Only an independent pilot
                reviewer can approve a credential. The practice name, district
                and species will be visible to owners.
              </p>
              <form className="grid" onSubmit={submit("apply")}>
                <label>
                  Practice name
                  <input name="name" required maxLength={100} />
                </label>
                <label>
                  Service area
                  <select name="district" required>
                    {districts.map((d) => (
                      <option key={d}>{d}</option>
                    ))}
                  </select>
                </label>
                <label>
                  Animal specialty
                  <select name="species">
                    {[
                      "cattle",
                      "sheep",
                      "goat",
                      "horse",
                      "donkey",
                      "pig",
                      "chicken",
                    ].map((s) => (
                      <option key={s}>{s}</option>
                    ))}
                  </select>
                </label>
                <label>
                  Licensing body
                  <input name="issuer" required maxLength={100} />
                </label>
                <label>
                  Licence number
                  <input name="licence" required maxLength={100} />
                </label>
                <label>
                  Licence valid until
                  <input name="until" type="date" min={book.today} required />
                </label>
                <label>
                  Credential reference
                  <input required maxLength={100} name="evidence" />
                </label>
                <button>Submit application</button>
              </form>
            </details>
            {book.applications.map((a) => (
              <p key={a.id}>
                {a.name} · {a.species} ·{" "}
                {a.until < book.today
                  ? "Expired"
                  : a.verified
                    ? "Verified"
                    : "Pending verification"}
              </p>
            ))}
          </article>
        </>
      )}
    </fieldset>
  );
}
