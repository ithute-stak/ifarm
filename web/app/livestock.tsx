"use client";
import { useEffect, useState, useRef, FormEvent } from "react";
type Animal = {
  id: string;
  number: string;
  species: string;
  breed: string;
  blocked: boolean;
  tags: string[];
};
type Offer = {
  id: string;
  animal: string;
  number: string;
  species: string;
  breed: string;
  mine: boolean;
  price: number;
  closes: string | null;
  step: number;
  high: number | null;
  weight: number | null;
};
type Deal = {
  id: string;
  animal: string;
  number: string;
  price: number;
  selling: boolean;
  seller_ok: boolean;
  buyer_ok: boolean;
  completed: string | null;
  cancelled: string | null;
};
type Book = { animals: Animal[]; offers: Offer[]; deals: Deal[] };
type Detail = {
  number: string;
  qr: string;
  photo: string | null;
  species: string;
  breed: string;
  sex: string;
  born: string;
  estimated: boolean;
  markings: string;
  tags: { type: string; issuer: string; value: string }[];
  parents: { relation: string; number: string }[];
  history: { start: string; end: string | null; mine: boolean }[];
  flags: string[];
  events: {
    kind: string;
    day: string;
    weight: number | null;
    notes: string | null;
  }[];
};
const money = (n: number) => "M" + (n / 100).toFixed(2);
const date = (s: string) => new Date(s).toLocaleString();
function TagFields() {
  return (
    <>
      <label>
        Tag type
        <select name="tag_kind">
          <option value="ear">Ear tag</option>
          <option value="rfid">RFID</option>
        </select>
      </label>
      <label>
        Tag issuer
        <input required maxLength={100} name="issuer" />
      </label>
      <label>
        Tag number
        <input required maxLength={100} name="tag" />
      </label>
    </>
  );
}
export default function Livestock({
  api,
  role,
}: {
  api: (path: string, body?: object) => Promise<any>;
  role: string;
}) {
  const [book, set] = useState<Book>({ animals: [], offers: [], deals: [] });
  const [id, pick] = useState(""),
    [detail, show] = useState<Detail | null>(null);
  const [busy, lock] = useState(true),
    [message, tell] = useState(""),
    [query, search] = useState("");
  const retry = useRef({ data: "", key: "" });
  const trade = role === "owner" || role === "buyer";
  async function load(selected = "", body?: object, form?: HTMLFormElement) {
    lock(true);
    tell("");
    let saved = false;
    try {
      if (body) {
        const data = JSON.stringify(body);
        if (retry.current.data !== data)
          retry.current = { data, key: crypto.randomUUID() };
        const response = await api("livestock", {
          ...body,
          request_id: retry.current.key,
        });
        retry.current = { data: "", key: "" };
        saved = true;
        form?.reset();
        if ("action" in body && body.action === "register") {
          selected = response.animal;
          search("");
        }
      }
      const b: Book = await api("livestock");
      set(b);
      if (!b.animals.some((a) => a.id === selected)) selected = "";
      pick(selected);
      show(selected ? await api("livestock/" + selected) : null);
      if (saved) tell("Saved.");
    } catch (e) {
      show(null);
      tell(saved ? "Saved. Refresh to see changes." : String(e));
    } finally {
      lock(false);
    }
  }
  useEffect(() => {
    void load();
  }, []);
  function submit(action: string, extra: object = {}) {
    return async (e: FormEvent<HTMLFormElement>) => {
      e.preventDefault();
      const form = e.currentTarget;
      const fields: Record<string, unknown> = { action, ...extra };
      for (const [name, v] of new FormData(form).entries()) {
        if (v === "") continue;
        if (v instanceof File) {
          if (!v.size || v.size > 2097152) {
            tell("Choose a photo up to 2 MiB.");
            return;
          }
          const reader = new FileReader();
          lock(true);
          reader.onload = () =>
            void load(
              id,
              { ...fields, image: String(reader.result).split(",")[1] },
              form,
            );
          reader.onerror = () => {
            tell("Could not read photo.");
            lock(false);
          };
          reader.readAsDataURL(v);
          return;
        }
        fields[name] =
          name === "closes"
            ? new Date(v).toISOString()
            : name === "estimated"
              ? true
              : ["amount", "step"].includes(name)
                ? Number(v)
                : v;
      }
      if (
        action === "flag" &&
        !confirm(
          "Stop sales and cancel any pending transfer? Only an operator can resolve a report.",
        )
      )
        return;
      void load(id, fields, form);
    };
  }
  const matches = book.animals.filter((a) =>
    [a.number, a.breed, a.species, ...a.tags].some((t) =>
      t.toLowerCase().includes(query.trim().toLowerCase()),
    ),
  );
  const d = detail;
  return (
    <fieldset disabled={busy} className="livestock production">
      <article>
        <span>Livestock · Test workspace</span>
        <h2>Animal passports</h2>
        <p>
          Use sample records only. Sales simulate the handover process. No funds
          move.
        </p>
        <button onClick={() => load(id)}>Refresh livestock</button>
        {role !== "buyer" && (
          <details>
            <summary>Register an animal</summary>
            <form className="grid" onSubmit={submit("register")}>
              <label>
                Species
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
                Breed
                <input name="breed" required maxLength={100} />
              </label>
              <label>
                Sex
                <select name="sex">
                  <option>female</option>
                  <option>male</option>
                </select>
              </label>
              <label>
                Birth date
                <input name="day" type="date" required />
              </label>
              <label>
                Estimated date
                <input type="checkbox" name="estimated" />
              </label>
              <label>
                Markings
                <input name="markings" required maxLength={100} />
              </label>
              <label>
                Proof reference
                <input name="evidence" required maxLength={100} />
              </label>
              <TagFields />
              {["dam", "sire"].map((p) => (
                <label key={p}>
                  {p} (optional)
                  <select name={p}>
                    <option value="">Unknown</option>
                    {book.animals.map((a) => (
                      <option key={a.id} value={a.id}>
                        {a.tags.join(", ")} · {a.species}
                      </option>
                    ))}
                  </select>
                </label>
              ))}
              <button>Create passport</button>
            </form>
          </details>
        )}
        <label>
          Find by passport, tag or breed
          <input
            type="search"
            placeholder="Paste a scanned number"
            value={query}
            onChange={(e) => search(e.target.value)}
          />
        </label>
        <div className="grid">
          {matches.map((a) => (
            <button
              key={a.id}
              aria-pressed={id === a.id}
              onClick={() => load(a.id)}
            >
              {a.tags.join(" · ")} · {a.breed} {a.species}
              {a.blocked ? " · On hold" : ""}
            </button>
          ))}
        </div>
        {!matches.length && <p>No matching animals in this workspace.</p>}
      </article>
      <p role="status">{busy ? "Updating…" : message}</p>
      {d && (
        <article key={id}>
          <span>
            {d.species} · {d.sex}
          </span>
          <h2>{d.breed}</h2>
          <b>{d.number}</b>
          <div className="row">
            {d.photo && (
              <img
                src={"data:image/jpeg;base64," + d.photo}
                alt="Animal portrait"
              />
            )}
            <a
              download={d.number + ".png"}
              href={"data:image/png;base64," + d.qr}
            >
              <img
                src={"data:image/png;base64," + d.qr}
                alt="Download passport QR code"
              />
            </a>
          </div>
          <p>
            Born {d.born} {d.estimated && "(estimated)"} · {d.markings}
          </p>
          {d.tags.map((t) => (
            <p key={JSON.stringify(t)}>
              {t.type} · {t.issuer} · {t.value}
            </p>
          ))}
          {d.parents.map((p) => (
            <p key={p.relation}>
              {p.relation} · {p.number}
            </p>
          ))}
          <details>
            <summary>Ownership history ({d.history.length})</summary>
            {d.history.map((h) => (
              <p key={h.start}>
                {h.mine ? "This workspace" : "Previous owner"} · {date(h.start)}{" "}
                – {h.end ? date(h.end) : "present"}
              </p>
            ))}
          </details>
          <p>
            Photos and animal records follow the passport. Leave out personal
            information.
          </p>
          <details>
            <summary>Add tag or photo</summary>
            <form className="grid" onSubmit={submit("tag", { animal: id })}>
              <TagFields />
              <button>Add tag</button>
            </form>
            <form className="grid" onSubmit={submit("photo", { animal: id })}>
              <label>
                JPEG or PNG up to 2 MiB and 12 MP
                <input
                  name="image"
                  type="file"
                  required
                  accept="image/png,image/jpeg"
                />
              </label>
              <button>Save photo</button>
            </form>
          </details>
          <details>
            <summary>Record weight or breeding</summary>
            {["weight", "breeding"].map((kind) => (
              <form
                className="grid"
                key={kind}
                onSubmit={submit(kind, { animal: id })}
              >
                <label>
                  {kind} date
                  <input type="date" name="day" required />
                </label>
                {kind === "weight" ? (
                  <label>
                    Weight (kg)
                    <input
                      type="number"
                      min=".001"
                      step=".001"
                      name="weight"
                      required
                    />
                  </label>
                ) : (
                  <label>
                    Breeding notes
                    <input name="notes" maxLength={100} required />
                  </label>
                )}
                <button>Save {kind}</button>
              </form>
            ))}
          </details>
          {d.events.map((v, i) => (
            <p key={i}>
              {v.day} · {v.weight ? v.weight + " kg" : v.kind + " · " + v.notes}
            </p>
          ))}
          {d.flags.length ? (
            <strong>Sales blocked · {d.flags.join(", ")}</strong>
          ) : (
            <>
              {trade &&
                !book.offers.some((o) => o.animal === id) &&
                !book.deals.some(
                  (t) => t.animal === id && !t.completed && !t.cancelled,
                ) && (
                  <details>
                    <summary>Offer for sale</summary>
                    <p>
                      For a fixed price leave both auction fields empty. For
                      bidding fill in both.
                    </p>
                    <form
                      className="grid"
                      onSubmit={submit("list", { animal: id })}
                    >
                      <label>
                        Price or opening bid (lisente)
                        <input name="amount" type="number" min="1" required />
                      </label>
                      <label>
                        Auction ends (device time)
                        <input name="closes" type="datetime-local" />
                      </label>
                      <label>
                        Minimum increase (lisente)
                        <input type="number" min="1" name="step" />
                      </label>
                      <button>List animal</button>
                    </form>
                  </details>
                )}
              <details>
                <summary>Report a problem</summary>
                <form
                  className="grid"
                  onSubmit={submit("flag", { animal: id })}
                >
                  <label>
                    Reason
                    <select name="reason">
                      <option>lost</option>
                      <option>stolen</option>
                      <option>ownership dispute</option>
                    </select>
                  </label>
                  <button>Block sale</button>
                </form>
              </details>
            </>
          )}
        </article>
      )}
      <h2>Livestock market</h2>
      {!book.offers.length && <p>No open listings.</p>}
      {book.offers.map((o) => {
        const args = { listing: o.id, animal: o.animal };
        const ended = o.closes && Date.parse(o.closes) <= Date.now();
        const min = o.high ? o.high + o.step : o.price;
        return (
          <article key={o.id}>
            <span>
              {o.mine ? "Your listing" : o.species} ·{" "}
              {o.closes ? "Auction" : "Fixed price"}
            </span>
            <h3>
              {o.breed} · {money(o.high ?? o.price)}{" "}
              {o.weight && " · " + o.weight + " kg"}
            </h3>
            <small>{o.number}</small>
            {o.closes && (
              <p>
                {o.high ? "Highest bid" : "Opening bid"} · Ends {date(o.closes)}
              </p>
            )}
            {trade &&
              (o.mine ? (
                <div className="row">
                  {ended ? (
                    <button
                      onClick={() => load(id, { ...args, action: "close" })}
                    >
                      Close auction
                    </button>
                  ) : (
                    !o.high && (
                      <button
                        onClick={() =>
                          load(id, { ...args, action: "withdraw" })
                        }
                      >
                        Withdraw listing
                      </button>
                    )
                  )}
                </div>
              ) : o.closes ? (
                ended ? (
                  <p>Bidding ended</p>
                ) : (
                  <form className="grid" onSubmit={submit("bid", args)}>
                    <label>
                      Bid in lisente (minimum {min})
                      <input type="number" min={min} name="amount" required />
                    </label>
                    <button>Place bid</button>
                  </form>
                )
              ) : (
                <div className="row">
                  <button
                    onClick={() =>
                      load(id, { ...args, action: "buy", amount: o.price })
                    }
                  >
                    Request purchase
                  </button>
                </div>
              ))}
          </article>
        );
      })}
      {!!book.deals.length && <h2>Transfers</h2>}
      {book.deals.map((t) => {
        const act = (action: string) =>
          load(id, { action, animal: t.animal, deal: t.id });
        return (
          <article key={t.id}>
            <span>
              {t.selling ? "Sale" : "Purchase"} · {money(t.price)}
            </span>
            {t.number}
            <p>
              {t.cancelled
                ? "Cancelled"
                : t.completed
                  ? "Transferred " + date(t.completed)
                  : t.seller_ok && t.buyer_ok
                    ? "Awaiting independent review"
                    : "Seller " +
                      (t.seller_ok ? "confirmed" : "pending") +
                      " · Buyer " +
                      (t.buyer_ok ? "confirmed" : "pending")}
            </p>
            {trade && !t.completed && !t.cancelled && (
              <div className="row">
                {!(t.selling ? t.seller_ok : t.buyer_ok) && (
                  <button onClick={() => act("confirm")}>
                    Confirm transfer
                  </button>
                )}
                <button onClick={() => act("cancel")}>Cancel transfer</button>
              </div>
            )}
          </article>
        );
      })}
    </fieldset>
  );
}
