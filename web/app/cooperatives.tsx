"use client";
import { FormEvent, useEffect, useRef, useState } from "react";
type Offer = {
  id: string;
  group: string;
  product: string;
  unit: string;
  pack: string;
  size: number;
  price: number;
  area: string;
  available: number;
};
type Group = {
  id: string;
  title: string;
  host: boolean;
  member: boolean;
  pending: boolean;
  count: number;
  requests: { id: string; name: string }[];
};
type Book = {
  owner: boolean;
  today: string;
  groups: Group[];
  market: Offer[];
  offers: (Offer & { batch: string })[];
  rounds: {
    id: string;
    group: string;
    item: string;
    unit: string;
    deadline: string;
    closed: boolean;
    mine: number;
    total: number;
    contributors: number;
  }[];
  orders: {
    group: string;
    cart: string;
    order: string;
    area: string;
    packs: number;
    pack: string;
    product: string;
    total: number;
    until: string;
    state: string;
  }[];
};
type Result = { id: string; orders: string[] };
type Save = (body: object, form?: HTMLFormElement) => Promise<void>;
const money = (v: number) => "M" + (v / 100).toFixed(2);
function Basket({ offers, save }: { offers: Offer[]; save: Save }) {
  const [wanted, change] = useState("");
  const first = offers[0],
    available = offers.reduce((s, o) => s + o.available, 0);
  let remaining = Number(wanted),
    total = 0;
  const lines = offers.flatMap((o) => {
    const packs = Math.min(o.available, remaining);
    if (!(packs > 0)) return [];
    remaining -= packs;
    total += packs * o.price;
    return [{ packs, offer: o.id, price: o.price, size: o.size }];
  });
  return (
    <article>
      <span>
        {first.product} · {first.pack} of {first.size} {first.unit}
      </span>
      <h3>{available} packs available</h3>
      {offers.map((o) => (
        <p key={o.id}>
          {o.area} · {o.available} packs at {money(o.price)} each
        </p>
      ))}
      <form
        onSubmit={(e) => {
          e.preventDefault();
          void save({ action: "checkout", group: first.group, lines });
        }}
      >
        <label>
          Packs needed
          <input
            type="number"
            min="1"
            max={Math.min(available, 1000000)}
            required
            value={wanted}
            onChange={(e) => change(e.target.value)}
          />
        </label>
        {lines.length > 0 && (
          <>
            <small>Pickup plan · lowest price first</small>
            {lines.map((x) => (
              <p key={x.offer}>
                {offers.find((o) => o.id === x.offer)?.area} · {x.packs} ×{" "}
                {money(x.price)} = {money(x.packs * x.price)}
              </p>
            ))}
            {remaining > 0 ? (
              <p>Short by {remaining} packs.</p>
            ) : lines.length > 50 ? (
              <p>Choose a smaller quantity to stay within 50 offers.</p>
            ) : (
              <button>
                Reserve {wanted} packs · {money(total)}
              </button>
            )}
          </>
        )}
      </form>
    </article>
  );
}
export default function Cooperatives({
  api,
  refresh,
}: {
  api: (path: string, body?: object) => Promise<Book | Result>;
  refresh: () => Promise<unknown>;
}) {
  const [book, set] = useState<Book>(),
    [busy, lock] = useState(true),
    [message, tell] = useState(""),
    [selected, pick] = useState("");
  const retry = useRef({ key: "", data: "" });
  async function load(body?: object, form?: HTMLFormElement) {
    lock(true);
    tell("");
    let saved = false;
    try {
      if (body) {
        const data = JSON.stringify(body);
        if (data !== retry.current.data)
          retry.current = { key: crypto.randomUUID(), data };
        const response = await api("cooperatives", {
          ...body,
          request_id: retry.current.key,
        });
        saved = true;
        retry.current = { key: "", data: "" };
        form?.reset();
        if ("id" in response && "action" in body && body.action === "create")
          pick(response.id);
        if ("orders" in response && response.orders.length) {
          tell(
            "Reserved. Review each pickup below and follow confirmation in Orders.",
          );
          await refresh();
        } else tell("Saved.");
      }
      const data = await api("cooperatives");
      if ("groups" in data) set(data);
    } catch (e) {
      set(undefined);
      tell(saved ? "Saved. Refresh to see updates." : String(e));
    } finally {
      lock(false);
    }
  }
  useEffect(() => {
    void load();
  }, []);
  const g =
    book?.groups.find((x) => x.id === selected) ??
    book?.groups.find((x) => x.member) ??
    book?.groups[0];
  const group = g?.id;
  function form(action: string, extra: object = {}) {
    return (e: FormEvent<HTMLFormElement>) => {
      e.preventDefault();
      const f = e.currentTarget,
        values: Record<string, unknown> = { action, ...extra };
      for (const [k, v] of new FormData(f))
        values[k] = k === "amount" ? Number(v) : v;
      void load(values, f);
    };
  }
  const pools = new Map<string, Offer[]>();
  for (const o of book?.market ?? []) {
    if (o.group !== group) continue;
    const key = JSON.stringify([o.group, o.product, o.pack, o.size, o.unit]);
    pools.set(key, [...(pools.get(key) ?? []), o]);
  }
  const rounds = book?.rounds.filter((x) => x.group === group) ?? [];
  const orders = book?.orders.filter((x) => x.group === group) ?? [];
  return (
    <fieldset disabled={busy} className="production livestock">
      <article>
        <span>Cooperatives · Pilot</span>
        <h2>Buy and sell together</h2>
        <p>
          Combine offers from several farms in one reservation. Each seller
          confirms collection separately. No money moves.
        </p>
        <button onClick={() => load()}>Refresh cooperatives</button>
        {book?.owner && !book.groups.some((x) => x.host) && (
          <details>
            <summary>Start a cooperative</summary>
            <form className="grid" onSubmit={form("create")}>
              <label>
                Public cooperative name
                <input name="title" required maxLength={100} />
              </label>
              <button>Create cooperative</button>
            </form>
          </details>
        )}
        {g && (
          <div className="grid">
            <label>
              Choose cooperative
              <select
                value={group}
                onChange={(e) => {
                  pick(e.target.value);
                  tell("");
                }}
              >
                {book?.groups.map((x) => (
                  <option key={x.id} value={x.id}>
                    {x.title}
                  </option>
                ))}
              </select>
            </label>
          </div>
        )}
        {book && !g && <p>No cooperatives yet.</p>}
      </article>
      <p role="status">{busy ? "Updating…" : message}</p>
      {book && g && (
        <div key={g.id}>
          <article>
            <span>
              {g.host
                ? "Coordinator"
                : g.member
                  ? "Member"
                  : g.pending
                    ? "Application pending"
                    : "Directory"}
            </span>
            <h2>{g.title}</h2>
            <p>Participating workspaces · {g.count}</p>
            {book.owner &&
              !g.host &&
              (g.member || g.pending ? (
                <button
                  onClick={() => {
                    if (
                      !g.member ||
                      confirm(
                        "Leave and remove your shared offers and open pledges? Existing orders stay in place.",
                      )
                    )
                      void load({ action: "leave", group });
                  }}
                >
                  {g.member ? "Leave cooperative" : "Cancel application"}
                </button>
              ) : (
                <>
                  <p>The coordinator will see your workspace name.</p>
                  <button onClick={() => load({ action: "apply", group })}>
                    Request membership
                  </button>
                </>
              ))}
            {g.requests.map((a) => (
              <div className="row" key={a.id}>
                <b>{a.name}</b>
                <button
                  onClick={() =>
                    load({ action: "accept", group, application: a.id })
                  }
                >
                  Accept member
                </button>
                <button
                  onClick={() =>
                    load({ action: "decline", group, application: a.id })
                  }
                >
                  Decline
                </button>
              </div>
            ))}
            {g.member && (
              <details>
                <summary>Share my produce</summary>
                <p>
                  Share a published offer with this group. It stays on the
                  regular market and draws from the same stock. Buyers see the
                  public pickup area.
                </p>
                {!book.offers.length && (
                  <p>Publish eligible stock in Farm or Production first.</p>
                )}
                {book.offers.map((o) => (
                  <div key={o.id} className="row">
                    <b>
                      {o.batch} · {o.product}
                    </b>
                    {o.available} packs · {money(o.price)}
                    {o.group && o.group !== group ? (
                      <small>Shared elsewhere</small>
                    ) : (
                      <button
                        onClick={() =>
                          load({
                            action: o.group ? "unshare" : "share",
                            group,
                            offer: o.id,
                          })
                        }
                      >
                        {o.group ? "Stop sharing" : "Share offer"}
                      </button>
                    )}
                  </div>
                ))}
              </details>
            )}
          </article>
          {orders.length > 0 && (
            <article>
              <h3>My cooperative orders</h3>
              {Array.from(new Set(orders.map((o) => o.cart))).map((cart) => {
                const list = orders.filter((o) => o.cart === cart);
                return (
                  <div key={cart}>
                    <small>
                      Reservation {cart.slice(0, 8)} ·{" "}
                      {money(list.reduce((s, o) => s + o.total, 0))} original
                      total
                    </small>
                    {list.map((o) => (
                      <p key={o.order}>
                        {o.product} · {o.area} · {o.packs} × {o.pack} ·{" "}
                        {money(o.total)} · {o.state}
                        {o.state === "held" && (
                          <small>
                            Hold ends {new Date(o.until).toLocaleString()}
                          </small>
                        )}
                      </p>
                    ))}
                  </div>
                );
              })}
            </article>
          )}
          <h2>Collective market</h2>
          {!pools.size && (
            <article>No other farms have eligible offers here yet.</article>
          )}
          {[...pools].map(([k, offers]) => (
            <Basket key={k} offers={offers} save={load} />
          ))}
          {g.member && (
            <>
              <h2>Bulk buying</h2>
              <article>
                <p>
                  Pool requests for supplies. Quantities are for planning only.
                  No supplier order is sent.
                </p>
                {g.host && (
                  <details>
                    <summary>Open a purchasing round</summary>
                    <form className="grid" onSubmit={form("open", { group })}>
                      <label>
                        Supply item
                        <input name="item" required maxLength={100} />
                      </label>
                      <label>
                        Order unit
                        <input
                          name="unit"
                          required
                          placeholder="50 kg bag"
                          maxLength={100}
                        />
                      </label>
                      <label>
                        Last day in Lesotho
                        <input
                          name="deadline"
                          type="date"
                          min={book.today}
                          required
                        />
                      </label>
                      <button>Open round</button>
                    </form>
                  </details>
                )}
                {!rounds.length && <p>No purchasing rounds yet.</p>}
              </article>
              {rounds.map((r) => (
                <article key={r.id}>
                  <span>
                    {r.closed
                      ? "Closed"
                      : r.deadline < book.today
                        ? "Ended"
                        : "Open"}{" "}
                    · {r.deadline}
                  </span>
                  <h3>
                    {r.item} · {r.total} × {r.unit}
                  </h3>
                  <p>
                    Contributors · {r.contributors} · Your quantity · {r.mine}
                  </p>
                  {!r.closed && r.deadline >= book.today && (
                    <>
                      <form
                        key={r.mine}
                        className="grid"
                        onSubmit={form("pledge", { group, round: r.id })}
                      >
                        <label>
                          My quantity (0 to withdraw)
                          <input
                            name="amount"
                            type="number"
                            required
                            min={0}
                            max={1000000}
                            defaultValue={r.mine}
                          />
                        </label>
                        <button>Save quantity</button>
                      </form>
                      {g.host && (
                        <div className="row">
                          <button
                            onClick={() => {
                              if (
                                confirm(
                                  "Close this round and freeze the total?",
                                )
                              )
                                void load({
                                  action: "close",
                                  group,
                                  round: r.id,
                                });
                            }}
                          >
                            Close round
                          </button>
                        </div>
                      )}
                    </>
                  )}
                </article>
              ))}
            </>
          )}
        </div>
      )}
    </fieldset>
  );
}
