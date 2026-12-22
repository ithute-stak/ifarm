import type { FormEvent } from "react";
type Batch = {
  id: string;
  name: string;
  supplier: string;
  code: string;
  expiry: string;
  remaining: number;
  received: number;
  reason: string | null;
};
export type Pharmacy =
  | { enabled: false }
  | {
      enabled: true;
      today: string;
      items: { id: string; name: string; kind: string }[];
      batches: Batch[];
      orders: { id: string; referral: string; batch: string; packs: number }[];
      history: { name: string; code: string; packs: number; day: string }[];
    };
type Props = {
  stock: Extract<Pharmacy, { enabled: true }>;
  submit: (
    action: string,
    extra?: object,
  ) => (e: FormEvent<HTMLFormElement>) => void;
};
function usable(b: Batch, today: string) {
  return !b.reason && b.expiry >= today && b.remaining > 0;
}
function Quantity({ label }: { label: string }) {
  return (
    <label>
      {label}
      <input name="packs" type="number" required min={1} max={100000} />
    </label>
  );
}
export function Inventory({ stock, submit }: Props) {
  return (
    <article>
      <span>Clinic pharmacy · Simulation</span>
      <h2>Stock by batch</h2>
      <p>
        Use fictional suppliers and training packs. Batch codes appear on the
        animal passport.
      </p>
      <details>
        <summary>Receive stock</summary>
        <form className="grid" onSubmit={submit("receive")}>
          <label>
            Training product
            <select name="item">
              {stock.items.map((i) => (
                <option key={i.id} value={i.id}>
                  {i.name} · {i.kind}
                </option>
              ))}
            </select>
          </label>
          <label>
            Supplier
            <input name="supplier" maxLength={100} required />
          </label>
          <label>
            Batch code
            <input name="code" maxLength={100} required />
          </label>
          <label>
            Expiry date
            <input name="expiry" type="date" required min={stock.today} />
          </label>
          <Quantity label="Packs received" />
          <button>Save batch</button>
        </form>
      </details>
      {stock.batches.map((b) => (
        <details key={b.id}>
          <summary>
            {b.name} · {b.code} · {b.remaining} of {b.received} packs ·{" "}
            {b.reason
              ? "Quarantined"
              : b.expiry < stock.today
                ? "Expired"
                : b.remaining
                  ? "Available"
                  : "Empty"}
          </summary>
          <p>
            {b.supplier} · Expires {b.expiry}
          </p>
          {b.reason ? (
            <p>{b.reason}</p>
          ) : (
            <form
              className="grid"
              onSubmit={submit("quarantine", { batch: b.id })}
            >
              <label>
                Reason for permanent quarantine
                <input name="reason" required maxLength={100} />
              </label>
              <button>Quarantine batch</button>
            </form>
          )}
        </details>
      ))}
      {!!stock.history.length && (
        <details>
          <summary>Dispensing history</summary>
          {stock.history.map((h, i) => (
            <p key={i}>
              {new Date(h.day).toLocaleString()} · {h.name} · {h.code} ·{" "}
              {h.packs} packs
            </p>
          ))}
        </details>
      )}
    </article>
  );
}
export function Dispensing({
  stock,
  submit,
  referral,
}: Props & { referral: string }) {
  const order = stock.orders.find((q) => q.referral === referral);
  const batch = stock.batches.find((b) => b.id === order?.batch);
  const choices = stock.batches.filter((b) => usable(b, stock.today));
  if (!order)
    return (
      <details>
        <summary>Authorise clinic stock</summary>
        {choices.length ? (
          <form className="grid" onSubmit={submit("authorise", { referral })}>
            <label>
              Available batch
              <select name="batch" required defaultValue="">
                <option value="">Choose a batch</option>
                {choices.map((b) => (
                  <option key={b.id} value={b.id}>
                    {b.name} · {b.code} · {b.remaining} left · {b.expiry}
                  </option>
                ))}
              </select>
            </label>
            <Quantity label="Packs to authorise" />
            <button>Authorise packs</button>
          </form>
        ) : (
          <p>Receive a usable batch first.</p>
        )}
        <p>
          Authorisation does not reserve stock. Stock is checked again at
          dispensing.
        </p>
      </details>
    );
  return (
    <>
      <h3>Authorised · {order.packs} packs</h3>
      <p>
        {batch?.name} · {batch?.code} · Expires {batch?.expiry}
      </p>
      {batch && usable(batch, stock.today) && batch.remaining >= order.packs ? (
        <form onSubmit={submit("dispense", { order: order.id })}>
          <div className="grid">
            <label>
              Private visit assessment
              <input name="assessment" required maxLength={500} />
            </label>
            <label>
              Next visit (optional)
              <input name="due" type="date" min={stock.today} />
            </label>
            <button>Dispense and close referral</button>
          </div>
        </form>
      ) : (
        <p>
          Batch unavailable. Cancel this authorisation before selecting another.
        </p>
      )}
      <form className="row" onSubmit={submit("cancel", { order: order.id })}>
        <button>Cancel authorisation</button>
      </form>
    </>
  );
}
