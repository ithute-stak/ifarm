"use client";

import { useEffect, useState } from "react";

type Area = {
  district: string;
  price?: number;
  offered?: number;
  wanted?: number;
  balance?: number;
  sellers?: number;
  buyers?: number;
  usable?: number;
  change?: number | null;
};
type Week = {
  week: string;
  districts: Area[];
  price: number | null;
  coverage: number;
  offered: number | null;
  wanted: number | null;
  change: number | null;
  matched: number;
  usable?: number | null;
  production_coverage?: number;
};
type Outlook = {
  products: { code: string; unit: string; name: string; weeks: Week[] }[];
  productionAllowed: boolean;
  districts: string[];
};
const qty = (n: number) => n.toLocaleString("en-GB", { maximumFractionDigits: 4 });
const price = (n: number) => "M" + n.toLocaleString("en-GB", { minimumFractionDigits: 2, maximumFractionDigits: 4 });
const change = (n?: number | null) => n == null ? "No comparison" :
  n === 0 ? "Unchanged" : (n > 0 ? "Up " : "Down ") + price(Math.abs(n));
const date = (day: string) => new Date(day+"T00:00:00Z").toLocaleDateString("en-GB",
  { day:"numeric", month:"short", timeZone:"UTC" });

export default function MarketIntelligence({ api, survey }: {
  api: (path: string) => Promise<Outlook>; survey: () => void;
}) {
  const [data, set] = useState<Outlook>();
  const [code, product] = useState("EGG");
  const [index, week] = useState(3);
  const [area, district] = useState("");
  const [sort, order] = useState("balance");
  const [error, warn] = useState(false);
  useEffect(() => {
    let live = true;
    api("market-intelligence").then(result => { if (live) set(result); })
      .catch(() => { if (live) warn(true); });
    return () => { live = false; };
  }, []);
  if (!data) return <article role="status">{error ? "Could not load reports. Select Refresh to retry." : "Loading reviewed reports…"}</article>;
  const item = data.products.find(p => p.code === code) ?? data.products[0];
  if (!item) return <article>No products registered.</article>;
  const current = item.weeks[index];
  const sample = (w: Week) => area ? w.districts.find(d => d.district === area) : w;
  const focus = sample(current);
  const peak = Math.max(...item.weeks.map(w => sample(w)?.price ?? 0));
  const rows = [...current.districts].sort((a,b) => {
    const metric = (x: Area) => sort === "price" ? x.price : x.balance;
    return ((metric(b) ?? -Infinity) - (metric(a) ?? -Infinity)) || a.district.localeCompare(b.district);
  });
  const highest = [...rows].sort((a,b) => (b.balance ?? 0)-(a.balance ?? 0)).find(r => (r.balance ?? 0)>0);
  const unit = item.unit === "each" && item.code === "EGG" ? "egg" : item.unit;
  const units = item.code === "EGG" ? "eggs" : item.unit;
  const value = (n?: number | null) => n == null ? "—" : qty(n);
  const max = Math.max(1,...rows.map(r => Math.max(r.offered ?? 0,r.wanted ?? 0)));
  return <section className="marketIntel">
    <article>
      <div className="grid">
        <label>Survey product<select value={item.code} onChange={e => product(e.target.value)}>
          {data.products.map(p => <option key={p.code} value={p.code}>{p.name} ({p.unit})</option>)}
        </select></label>
        <label>Price series<select value={area} onChange={e => district(e.target.value)}>
          <option value="">All reporting districts</option>
          {data.districts.map(d => <option key={d}>{d}</option>)}
        </select></label>
      </div>
      <p>Four complete weeks in Lesotho. Select a week to compare districts. Figures come from reviewed pilot surveys.</p>
      <div className="intelHero">
        <div>{area ? area + " · Median asking price" : "Average of district median asking prices"}</div>
        <h2>{focus?.price == null ? "No reviewed price" : price(focus.price) + " / " + unit}</h2>
        <div>{change(focus?.change)} from the previous week
          {!area && current.matched > 0 && " · " + current.matched + " districts in both weeks"}</div>
        <div className="weekBars" aria-label="Asking prices by week">
          {item.weeks.map((w,i) => {
            const n = sample(w)?.price;
            return <button key={w.week} aria-pressed={index===i} onClick={() => week(i)}>
              <b>{n == null ? "—" : price(n)}</b>
              <i><em style={{height:(n && peak ? n/peak*100 : 0)+"%"}} /></i>
              {date(w.week)}
            </button>;
          })}
        </div>
      </div>
      <small>Weeks start on Monday. Each reporting district has equal weight. Dashes mean no published figure. These are asking prices, not completed sales.</small>
      <div className="intelStats">
        <div>Offered<b>{value(focus?.offered)}</b></div>
        <div>Requested<b>{value(focus?.wanted)}</b></div>
        {data.productionAllowed && <div>Usable output<b>{value(focus?.usable)}</b></div>}
      </div>
      <small>Quantities in {units}. Production is reported separately and may cover different farms.</small>
    </article>
    <article>
      <h3>District comparison · {current.week}</h3>
      <p>{current.coverage} of {data.districts.length} districts with survey data
        {data.productionAllowed && " · " + current.production_coverage + " with production data"}</p>
      {highest && <div className="intelLead">
        <strong>Market to check · {highest.district}</strong>
        <p>Requests exceeded offers by {qty(highest.balance!)} {units}
          {item.code === "EGG" && highest.balance! >= 30 && " (" + qty(Math.floor(highest.balance!/30)) + " full trays of 30)"}.
          Check current buyers, pack sizes and transport costs before sending stock.</p>
      </div>}
      {!current.coverage && <p>No reviewed market reports for this product and week.</p>}
      {!!current.coverage && !highest && <p>No reporting district showed requests above offers this week.</p>}
      <p>A survey gap cannot establish an actual shortage or guarantee a sale.</p>
      <label>Rank districts by<select value={sort} onChange={e => order(e.target.value)}>
        <option value="balance">Requests minus offers</option>
        <option value="price">Highest asking price</option>
      </select></label>
      {rows.map(row => <div className="intelRow" key={row.district}>
        <div className="row">
          <button aria-pressed={area===row.district} onClick={() => district(row.district)}>{row.district}</button>
          <strong>{row.price == null ? "—" : price(row.price) + " / " + unit}</strong>
        </div>
        {row.price != null && <>
          <small>{change(row.change)} · {row.sellers} sellers · {row.buyers} buyers</small>
          <div className="volume">Offered <i style={{width:(row.offered!/max*100)+"%"}} /> <b>{qty(row.offered!)}</b></div>
          <div className="volume demand">Requested <i style={{width:(row.wanted!/max*100)+"%"}} /> <b>{qty(row.wanted!)}</b></div>
          <strong>{row.balance === 0 ? "Equal quantities" :
            qty(Math.abs(row.balance!)) + " " + units + (row.balance! > 0 ? " more requested" : " more offered")}</strong>
        </>}
        {data.productionAllowed && <small>Usable output · {value(row.usable)} {units}</small>}
      </div>)}
      <button onClick={survey}>Open district survey</button>
    </article>
  </section>;
}
