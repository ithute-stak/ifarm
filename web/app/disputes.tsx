"use client";
import { useState } from "react";

const reasons = {
  damage: "Damaged goods",
  missing: "Missing quantity",
  wrong_product: "Wrong product",
  failed_delivery: "Failed delivery",
  automatic: "Cancelled or disputed trip",
};
type Line = {
  id: string; sale: string | null; product: string | null; area: string | null;
  packs: number | null; collected: boolean | null; amount: number; refund: number | null;
};
export type Issue = {
  id: string; buyer: boolean; reason: keyof typeof reasons; details: string | null;
  photo: boolean; opened: string; booking_state: string; decision: string | null;
  resolved: string | null; total: number; lines: Line[];
};
type Save = (body: object) => Promise<void>;
const money = (amount: number) => "M" + (amount / 100).toFixed(2);
const label = (line: Line) => line.sale
  ? line.area + " · " + line.product + " · " + line.packs + " packs · " + line.sale.slice(0,8)
  : "Transport";

export function ReportIssue({ id, save }: { id: string; save: Save }) {
  const [error, tell] = useState("");
  const [reading, lock] = useState(false);
  return <details>
    <summary>Report a delivery problem</summary>
    <p>Submit once before confirming delivery. This pauses automatic release. Only your buyer workspace and independent reviewers can see the report.</p>
    <form onSubmit={async e => {
      e.preventDefault();
      const data = new FormData(e.currentTarget);
      tell("");
      lock(true);
      try {
        const file = data.get("photo") as File;
        let photo;
        if (file?.name) {
          if (!file.size || file.size > 1048576 || !["image/jpeg","image/png"].includes(file.type)) {
            tell("Choose a JPEG or PNG up to 1 MiB.");
            return;
          }
          const reader = new FileReader();
          photo = await new Promise<string>((resolve, reject) => {
            reader.onload = () => resolve(String(reader.result).split(",")[1]);
            reader.onerror = reject;
            reader.readAsDataURL(file);
          });
        }
        await save({action:"report_issue", escrow:id, reason:data.get("reason"), details:data.get("details"), photo});
      } catch { tell("Could not read the evidence. Choose another image."); }
      finally { lock(false); }
    }}>
      <label>Problem type<select name="reason" required defaultValue="">
        <option value="">Select a problem</option>
        {Object.entries(reasons).filter(([key]) => key !== "automatic").map(([key,name]) =>
          <option key={key} value={key}>{name}</option>)}
      </select></label>
      <label>What happened?
        <textarea name="details" minLength={5} maxLength={1000} required />
      </label>
      <label>Optional evidence photo
        <input type="file" accept="image/jpeg,image/png" name="photo" />
      </label>
      <small>One still JPEG or PNG up to 1 MiB and 6 megapixels. Use synthetic evidence without personal details.</small>
      {error && <p role="alert">{error}</p>}
      <button disabled={reading}>Submit dispute</button>
    </form>
  </details>;
}

function Decision({ issue, save }: {issue: Issue; save: Save}) {
  const [amounts, set] = useState<Record<string,string>>({});
  const lines = issue.lines.map(l => ({id:l.id, refund:Math.round(Number(amounts[l.id] ?? "") * 100)}));
  const refund = lines.reduce((sum,l) => sum + l.refund,0);
  const failed = issue.booking_state === "active" && issue.reason === "failed_delivery";
  if (!failed && !["completed","cancelled"].includes(issue.booking_state))
    return <p>Wait for delivery confirmation or cancellation, then refresh.</p>;
  return <form onSubmit={e => {
    e.preventDefault();
    const decision = new FormData(e.currentTarget).get("decision");
    if (confirm("Finalize the simulated refund of " + money(refund) + " and release " +
      money(issue.total-refund) + "?" + (failed ? " This ends the active trip." : "")))
      void save({action:"resolve_issue", escrow:issue.id, booking_state:issue.booking_state,
        reason:issue.reason, decision, lines});
  }}>
    <p>Enter the buyer refund for every share. Enter zero to release a share in full.</p>
    {failed && <p>This decision will cancel the in-transit booking.</p>}
    {issue.lines.map(l => <label key={l.id}>
      Refund (M) · {label(l)} · up to {money(l.amount)}
      <input required type="number" step="0.01" min={l.sale && !l.collected ? l.amount/100 : 0}
        max={l.amount/100} value={amounts[l.id] ?? ""}
        onChange={e => set({...amounts,[l.id]:e.target.value})} />
      {l.sale && !l.collected && <small>Full refund required for uncollected goods.</small>}
    </label>)}
    <label>Decision shared with buyer<textarea required minLength={5} maxLength={1000} name="decision" /></label>
    <p>Refund {money(refund)} · Release {money(issue.total-refund)}</p>
    <button>Finalize simulation</button>
  </form>;
}

export function CaseFile({ issue, save, photo }: {
  issue: Issue; save: Save; photo: (id: string) => Promise<string>;
}) {
  const [image, show] = useState("");
  const [error, tell] = useState("");
  const refund = issue.lines.reduce((sum,l) => sum + (l.refund ?? 0),0);
  return <article className="caseFile">
    <span>{issue.buyer ? "My dispute" : "Independent review"} · {issue.booking_state}</span>
    <h3>{reasons[issue.reason]} · {money(issue.total)}</h3>
    <small>{new Date(issue.opened).toLocaleString()} · {issue.id}</small>
    <p>{issue.details}</p>
    {issue.photo && <button onClick={async () => {
      if (image) return show("");
      try { show(await photo(issue.id)); tell(""); }
      catch { tell("Evidence unavailable. Refresh logistics."); }
    }}>{image ? "Hide evidence" : "View evidence"}</button>}
    {error && <p role="alert">{error}</p>}
    {image && <img alt="Delivery evidence" src={"data:image/jpeg;base64,"+image} />}
    {issue.lines.map(l => <div key={l.id} className="allocation">
      <div>{label(l)}{l.sale && <small>{l.collected ? "Collected" : "Uncollected"}</small>}</div>
      <b>{money(l.amount)}</b>
      {l.refund !== null && <small>Refund {money(l.refund)} · Released {money(l.amount-l.refund)}</small>}
    </div>)}
    {issue.resolved ? <>
      <h3>Refunded {money(refund)} · Released {money(issue.total-refund)}</h3>
      <p>{issue.decision}</p>
      <small>Simulation finalized {new Date(issue.resolved).toLocaleString()}</small>
    </> : issue.buyer ? <p>Awaiting independent review. Confirm actual delivery only if received.</p> :
      <Decision issue={issue} save={save} />}
  </article>;
}
