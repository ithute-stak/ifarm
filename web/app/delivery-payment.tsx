"use client";

import { ReportIssue, type Issue } from "./disputes";

type State = "partial" | "held" | "released" | "refunded" | "review";
type Split = {
  items: { sale: string; amount: number }[];
  transport: number;
  total: number;
};
type Payment = Split & {
  id: string;
  state: State;
  held_at: string;
  changed_at: string | null;
};
export type Demo = {
  issues: Issue[];
  quotes: Record<string, Split>;
  payments: Record<string, Payment>;
  shares: {
    sale: string | null;
    booking: string | null;
    refund: number | null;
    state: State;
    amount: number;
    updated: string;
  }[];
};

const money = (n: number) => "M" + (n / 100).toFixed(2);
const status = {
  held: "Held until delivery",
  released: "Released",
  partial: "Partial refund",
  refunded: "Refunded to buyer",
  review: "Under review",
};

export function DeliveryPayment({ demo, booking, save }: {
  demo: Demo;
  booking: { id: string; pickup: string | null; stops?: { sale: string | null; pickup: string }[] };
  save: (data: object) => Promise<void>;
}) {
  const payment = demo.payments[booking.id];
  const split = payment ?? demo.quotes[booking.id];
  if (!split) return null;
  const when = payment && (payment.changed_at ?? payment.held_at);
  return <section className="deliveryPayment" aria-label="Simulated trip payment">
    <h3>Simulated escrow</h3>
    <p>No real money moves. Report problems before confirming delivery. Open disputes pause automatic release.</p>
    {split.items.map(item => {
      const area = booking.stops?.find(s => s.sale === item.sale)?.pickup ?? booking.pickup;
      return <div className="allocation" key={item.sale}>
        <div>Farmer · {area}<small>Order {item.sale.slice(0,8)}</small></div>
        <b>{money(item.amount)}</b>
      </div>;
    })}
    <div className="allocation"><div>Transport</div><b>{money(split.transport)}</b></div>
    <div className="allocation"><strong>Total</strong><b>{money(split.total)}</b></div>
    {payment ? <>
      <strong>Simulation · {status[payment.state]}</strong>
      {when && <small>{new Date(when).toLocaleString()}</small>}
      <small>Demo reference {payment.id}</small>
      {payment.state === "review" && <p>Automatic release and refund are paused.</p>}
      {(payment.state === "held" || demo.issues.some(i => i.id === payment.id && !i.resolved && i.reason === "automatic")) &&
        <ReportIssue id={payment.id} save={save} />}
    </> : <>
      <p>Optional before pickup. Cancellation before handover refunds the simulation unless disputed. After handover a cancellation requires review.</p>
      <button onClick={() => {
        if (confirm("Simulate holding " + money(split.total) + " for this trip? No real money moves."))
          void save({ action: "demo_hold", booking: booking.id, expected: split.total });
      }}>Simulate holding {money(split.total)}</button>
    </>}
  </section>;
}

export function MyShares({ demo }: { demo: Demo }) {
  if (!demo.shares.length) return null;
  return <article>
    <h3>My simulated allocations</h3>
    <p>Demo records only. No money was transferred.</p>
    {demo.shares.map(s => <div key={(s.sale ?? s.booking ?? "") + s.updated} className="allocation">
      <div>
        {s.sale ? "Order " + s.sale : "Transport booking " + s.booking}
        <small>{status[s.state]} · {new Date(s.updated).toLocaleString()}</small>
      </div>
      <b>{money(s.amount)}</b>
      {s.refund !== null && <small>Your released share {money(s.amount-s.refund)} · Returned to buyer {money(s.refund)}</small>}
    </div>)}
  </article>;
}
