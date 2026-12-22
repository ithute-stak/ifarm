"use client";
import { FormEvent, useEffect, useState, useRef } from "react";
type Enquiry = {
  id: string;
  kind: string;
  purpose: string;
  amount: number;
  until: string;
  state: string;
};
type FinanceBook = {
  owner: boolean;
  partners: { id: string; name: string; kind: string }[];
  requests: (Enquiry & { name: string })[];
  inbox: Enquiry[];
  sales: { id: string; amount: number }[];
  history: {
    id: string;
    reference: string;
    amount: number;
    sale: string;
    seller: boolean;
    state: string;
    variance: number | null;
    reviewed: string | null;
  }[];
};
const money = (n: number) => "M" + (n / 100).toFixed(2);
function details(x: Enquiry) {
  return (
    <>
      <span>
        {x.kind} · {x.state}
      </span>
      <h3>
        {x.purpose} · {money(x.amount)}
      </h3>
      <small>
        Request {x.id.slice(0, 8)} ·{" "}
        {["submitted", "reviewing"].includes(x.state)
          ? "Sharing until " + new Date(x.until).toLocaleString()
          : "Sharing stopped"}
      </small>
    </>
  );
}
export default function Finance({
  api,
}: {
  api: (path: string, body?: object) => Promise<FinanceBook | { id: string }>;
}) {
  const [book, set] = useState<FinanceBook>(),
    [busy, lock] = useState(true),
    [message, tell] = useState(""),
    [kind, choose] = useState("loan");
  const retry = useRef({ key: "", data: "" });
  async function load(body?: object, form?: HTMLFormElement) {
    lock(true);
    tell("");
    let saved = false;
    try {
      if (body) {
        const data = JSON.stringify(body);
        if (retry.current.data !== data)
          retry.current = { key: crypto.randomUUID(), data };
        await api("finance", { ...body, request_id: retry.current.key });
        saved = true;
        retry.current = { key: "", data: "" };
        form?.reset();
      }
      const result = await api("finance");
      if ("requests" in result) set(result);
      if (saved) tell("Saved in the pilot.");
    } catch (e) {
      set(undefined);
      tell(saved ? "Saved. Refresh finance." : String(e));
    } finally {
      lock(false);
    }
  }
  useEffect(() => {
    void load();
  }, []);
  function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const form = e.currentTarget,
      data = new FormData(form);
    const amount = Math.round(Number(data.get("amount")) * 100);
    void load(
      {
        action: "submit",
        kind,
        amount,
        partner: data.get("partner"),
        purpose: data.get("purpose"),
        consent: data.has("consent"),
      },
      form,
    );
  }
  const partners = book?.partners.filter((p) => p.kind === kind) ?? [];
  return (
    <fieldset disabled={busy} className="livestock production">
      <article>
        <span>Farm finance · Simulation</span>
        <h2>Loans, insurance and payments</h2>
        <p>
          Use fictional amounts only. The pilot cannot move funds, approve loans
          or issue insurance cover. No external providers receive data.
        </p>
        <button onClick={() => load()}>Refresh finance</button>
      </article>
      <p role="status">{busy ? "Updating…" : message}</p>
      {book && (
        <>
          {book.owner && (
            <article>
              <h3>Request a review</h3>
              <label>
                Enquiry type
                <select value={kind} onChange={(e) => choose(e.target.value)}>
                  <option value="loan">Farm loan</option>
                  <option value="insurance">Insurance quote</option>
                </select>
              </label>
              {!partners.length ? (
                <p>No test reviewer enrolled for this enquiry type.</p>
              ) : (
                <form key={kind} onSubmit={submit}>
                  <div className="grid">
                    <label>
                      Test reviewer
                      <select required name="partner" defaultValue="">
                        <option value="">Choose reviewer</option>
                        {partners.map((p) => (
                          <option key={p.id} value={p.id}>
                            {p.name}
                          </option>
                        ))}
                      </select>
                    </label>
                    <label>
                      Purpose
                      <select name="purpose">
                        <option>crops</option>
                        <option>livestock</option>
                        <option>equipment</option>
                        <option>inputs</option>
                      </select>
                    </label>
                    <label>
                      {kind === "loan" ? "Loan amount" : "Requested cover"}{" "}
                      (LSL)
                      <input
                        type="number"
                        step=".01"
                        min=".01"
                        max="1000000000"
                        name="amount"
                        required
                      />
                    </label>
                  </div>
                  <p>
                    Only the type, purpose, amount, request ID, status and
                    expiry are visible to the reviewer. You can withdraw before
                    closure.
                  </p>
                  <label>
                    <input type="checkbox" name="consent" required />I agree to
                    share this request with the selected test reviewer for up to
                    30 days.
                  </label>
                  <div className="row">
                    <button>Submit enquiry</button>
                  </div>
                </form>
              )}
            </article>
          )}
          {!!book.requests.length && <h2>My enquiries</h2>}
          {book.requests.map((x) => (
            <article key={x.id}>
              {details(x)}
              <p>{x.name}</p>
              {["submitted", "reviewing", "inactive"].includes(x.state) && (
                <button
                  onClick={() => load({ action: "withdraw", referral: x.id })}
                >
                  Withdraw enquiry
                </button>
              )}
              {x.state === "closed" && (
                <p>Review complete. No credit or cover issued.</p>
              )}
            </article>
          ))}
          {!!book.inbox.length && <h2>Reviewer inbox</h2>}
          {book.inbox.map((x) => (
            <article key={x.id}>
              {details(x)}
              <div className="row">
                {x.state === "submitted" ? (
                  <button
                    onClick={() => load({ action: "review", referral: x.id })}
                  >
                    Start review
                  </button>
                ) : (
                  <button
                    onClick={() => load({ action: "close", referral: x.id })}
                  >
                    Close without decision
                  </button>
                )}
              </div>
            </article>
          ))}
          <article>
            <span>iPay · Local simulator</span>
            <h2>Collected purchases</h2>
            <p>
              Test a result against the recorded sale total. A decline allows
              another attempt. A mismatch remains open for investigation.
            </p>
            {!book.sales.length && <small>No eligible purchases.</small>}
            {book.sales.map((s) => (
              <form
                key={s.id}
                onSubmit={(e) => {
                  e.preventDefault();
                  void load({
                    action: "simulate",
                    sale: s.id,
                    expected: s.amount,
                    scenario: new FormData(e.currentTarget).get("scenario"),
                  });
                }}
              >
                <small>Order {s.id}</small>
                <div className="grid">
                  <label>
                    Test outcome
                    <select required name="scenario" defaultValue="">
                      <option value="">Select outcome</option>
                      <option value="match">Exact match</option>
                      <option value="mismatch">One sente over</option>
                      <option value="decline">Decline</option>
                    </select>
                  </label>
                  <button>Simulate {money(s.amount)}</button>
                </div>
              </form>
            ))}
          </article>
          {!!book.history.length && <h2>Simulation history</h2>}
          {book.history.map((h) => (
            <article key={h.id}>
              <span>
                {h.seller ? "Seller" : "Buyer"} · {h.state}
              </span>
              <h3>{money(h.amount)} · Test only</h3>
              <small>{h.reference}</small>
              <small>Order {h.sale}</small>
              {h.variance !== null && (
                <p>Statement difference · {money(h.variance)}</p>
              )}
              {h.state === "discrepancy" && <b>Unresolved discrepancy</b>}
              {h.reviewed ? (
                <small>Reviewed {new Date(h.reviewed).toLocaleString()}</small>
              ) : (
                h.seller &&
                h.variance !== null && (
                  <div className="row">
                    <button
                      onClick={() =>
                        load({ action: "reconcile", payment: h.id })
                      }
                    >
                      Mark comparison reviewed
                    </button>
                  </div>
                )
              )}
            </article>
          ))}
        </>
      )}
    </fieldset>
  );
}
