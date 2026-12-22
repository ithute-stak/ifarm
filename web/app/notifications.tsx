"use client";

import { useEffect, useRef, useState } from "react";

type Alert = {
  item: string;
  category: string;
  destination: string;
  message: string;
  due: string | null;
  priority: number;
  seen: boolean;
};
type Inbox = { unread: number; items: Alert[] };
type Props = {
  api: (path: string, body?: object) => Promise<Inbox>;
  open: (destination: string) => void;
  disabled: boolean;
};

export default function Notifications({ api, open, disabled }: Props) {
  const [data, set] = useState<Inbox>();
  const [expanded, expand] = useState(false);
  const [filter, choose] = useState("");
  const [onlyNew, toggle] = useState(false);
  const [busy, lock] = useState(false);
  const [error, warn] = useState(false);
  const latest = useRef(0);
  const writing = useRef(false);
  const request = useRef(api);
  useEffect(() => { request.current = api; }, [api]);

  async function load(keys?: string[]) {
    if (writing.current) return false;
    const version = ++latest.current;
    if (keys) {
      writing.current = true;
      lock(true);
    }
    try {
      const result = keys
        ? await request.current("notifications/read", { items: keys })
        : await request.current("notifications");
      if (latest.current !== version) return false;
      set(result);
      warn(false);
      return true;
    } catch {
      if (latest.current === version) warn(true);
      return false;
    } finally {
      if (keys) { writing.current = false; lock(false); }
    }
  }

  useEffect(() => {
    function update() {
      if (!document.hidden) void load();
    }
    update();
    const timer = window.setInterval(update, 60000);
    document.addEventListener("visibilitychange", update);
    return () => {
      latest.current++;
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", update);
    };
  }, []);

  const items = data?.items ?? [];
  const categories = Array.from(new Set([...items.map(i => i.category), filter].filter(Boolean))).sort();
  const visible = items.filter(i => (!filter || i.category === filter) && (!onlyNew || !i.seen));
  const unread = visible.filter(i => !i.seen).map(i => i.item);
  return <>
    <button className="inboxButton" disabled={disabled || busy} aria-expanded={expanded}
      onClick={() => { if (!expanded) void load(); expand(!expanded); }}>
      Notifications {data && <b>{data.unread}</b>}{error && " !"}
    </button>
    {expanded && <section className="inboxPanel" aria-label="Notification centre">
      <h3>Notification centre</h3>
      <p role="status">{error ? "Could not update notifications. Check your connection." :
        data ? data.unread + " unread · Updated every minute while visible" : "Checking notifications…"}</p>
      <fieldset disabled={disabled || busy}>
        <div className="row">
          <label>Alert category
            <select value={filter} onChange={e => choose(e.target.value)}>
              <option value="">All categories</option>
              {categories.map(c => <option key={c}>{c}</option>)}
            </select>
          </label>
          <button aria-pressed={onlyNew} onClick={() => toggle(!onlyNew)}>Unread only</button>
          <button onClick={() => load()}>Check now</button>
          <button disabled={!unread.length} onClick={() => load(unread)}>Mark visible as read</button>
        </div>
        {data && !visible.length && <p>No matching notifications.</p>}
        {visible.map(i => <article key={i.item} className={i.seen ? "seenAlert" : "newAlert"}>
          <small>{i.category} · {i.seen ? "Read" : "Unread"}{i.due && " · " + i.due}</small>
          <h3>{i.message}</h3>
          <div className="row">
            <button onClick={async () => {
              if (!(await load([i.item]))) return;
              expand(false);
              open(i.destination);
            }}>Open {i.destination}</button>
            {!i.seen && <button onClick={() => load([i.item])}>Mark read</button>}
          </div>
        </article>)}
        {data && items.length === 100 && <p>Showing up to 100 alerts, unread first. Mark reviewed items as read to see more.</p>}
      </fieldset>
    </section>}
  </>;
}
