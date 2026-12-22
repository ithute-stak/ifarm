"use client";

import { useRef, useState } from "react";

export type Rating = {
  stars: number;
  count: number;
  quality: number | null;
  samples: number;
};

export function Score({ value, carrier = false }: { value?: Rating | null; carrier?: boolean }) {
  return <small className="tradeScore">
    {!value ? "No verified reviews yet" : <>
      ★ {value.stars.toFixed(1)}/5 {carrier ? "carrier service" : "farm reliability"} · {value.count} verified {value.count === 1 ? "review" : "reviews"}
      {!carrier && <div>{value.quality === null ? "No reviews for this product yet" :
        "Product quality " + value.quality.toFixed(1) + "/5 · " + value.samples + " ratings"}</div>}
    </>}
  </small>;
}

type Event = {
  kind: "farm" | "carrier"; target: string; completed: string; title: string;
  received: boolean; stars: number | null; quality: number | null;
  note: string | null; created: string | null;
};

function Stars({ title, name }: {title: string; name: string}) {
  return <label>{title}
    <select required name={name} defaultValue="">
      <option value="">Choose a score</option>
      {[5,4,3,2,1].map(n => <option key={n} value={n}>{n} / 5</option>)}
    </select>
  </label>;
}

export default function Reviews({ api }: {
  api: (path: string, body?: object) => Promise<any>;
}) {
  const [rows, set] = useState<Event[]>();
  const [busy, lock] = useState(false);
  const [message, tell] = useState("");
  const retry = useRef({ data: "", key: "" });
  async function refresh(body?: object) {
    if (busy) return;
    lock(true);
    tell("");
    let saved = false;
    try {
      if (body) {
        const data = JSON.stringify(body);
        if (data !== retry.current.data) retry.current = {data, key:crypto.randomUUID()};
        await api("reviews", {...body, request_id:retry.current.key});
        saved = true;
      }
      set(await api("reviews"));
      if (saved) tell("Review saved.");
    } catch (e) {
      tell(saved ? "Review saved. Refresh reviews to see it." : String(e));
    } finally { lock(false); }
  }
  const pending = rows?.filter(r => !r.stars) ?? [];
  const history = rows?.filter(r => r.stars) ?? [];
  return <article className="tradeReviews">
    <h3>Verified reviews</h3>
    <p>Rate a collected order or completed delivery once. Open disputes must be resolved first.</p>
    <button disabled={busy} onClick={() => refresh()}>{rows ? "Refresh reviews" : "View and write reviews"}</button>
    <p role="status">{busy ? "Updating reviews…" : message}</p>
    {rows && <fieldset disabled={busy}>
      <h3>Ready to rate ({pending.length})</h3>
      {pending.length > 0 && <p>1 means poor and 5 means excellent. Scores contribute to public averages. Only your workspace and the provider see your written feedback.</p>}
      {pending.map(r => <details key={r.target}>
        <summary>{r.kind === "farm" ? "Rate farm" : "Rate carrier"} · {r.title} · {r.target.slice(0,8)}</summary>
        <small>{new Date(r.completed).toLocaleString()}</small>
        <form onSubmit={e => {
          e.preventDefault();
          const form = new FormData(e.currentTarget);
          const note = String(form.get("note") ?? "").trim();
          void refresh({kind:r.kind, target:r.target, stars:Number(form.get("stars")),
            ...(r.kind === "farm" ? {quality:Number(form.get("quality"))} : {}),
            ...(note ? {note} : {})});
        }}>
          <Stars title={r.kind === "farm" ? "Farm reliability" : "Carrier service"} name="stars" />
          {r.kind === "farm" && <Stars title="Product quality" name="quality" />}
          <label>Private feedback (optional)<textarea name="note" maxLength={400} /></label>
          <small>Leave out phone numbers, addresses and payment details. Reviews are final.</small>
          <button>Submit review</button>
        </form>
      </details>)}
      <h3>Review history ({history.length})</h3>
      {history.map(r => <div className="reviewEvent" key={r.target}>
        <strong>{r.received ? "Received" : "Sent"} · {r.title}</strong>
        <small>{r.created && new Date(r.created).toLocaleDateString()} · {r.target.slice(0,8)}</small>
        <p>{r.kind === "carrier" ? "Carrier service" : "Farm reliability"} {r.stars}/5
          {r.quality && " · Product quality " + r.quality + "/5"}</p>
        {r.note && <p>{r.note}</p>}
      </div>)}
    </fieldset>}
  </article>;
}
