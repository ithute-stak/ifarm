"use client";

import { FormEvent, useEffect, useState } from "react";

type Product = {code:string; name:string; unit:string; basis:string};
type Inputs = {
  name:string; site:string; code:string; days:number; target:string; gross_yield:string;
  loss_percent:string; price:number; cost_per_input:number; fixed:number; transport:number;
};
type Projection = {
  basis:string; scale:string; output:string; surplus:string; variable:number; cost:number;
  revenue:number; profit:number; break_even:number; downside:number; downside_sales:string;
};
type Plan = { id:string; saved:string; inputs:Inputs; result:Projection };
type Book = {
  sites:{id:string;name:string}[];
  products:Product[];
  through:string;
  recent:{site:string;code:string;usable:number;days:number}[];
  week:string;
  markets:{code:string;district:string;price:number;gap:number}[];
  plans:Plan[];
};
type Preview = { inputs:Inputs; result:Projection; request:string };
const cash = (v:number) => (v < 0 ? "−" : "") + "M" + (Math.abs(v)/100).toFixed(2);
const qty = (v:string|number) => Number(v).toLocaleString("en-GB",{maximumFractionDigits:4});
const units = (p:Product) => p.code === "EGG" ? "eggs" : p.code === "CABBAGE" ? "heads" : p.unit;

const single = (p:Product) => p.code === "EGG" ? "egg" : p.code === "CABBAGE" ? "head" : p.unit;

function Results({ result:r, inputs:i, product:p }: {result:Projection;inputs:Inputs;product:Product}) {
  return <section className="projection">
    <h3>{i.name} · {i.days} days</h3>
    <div className="planFigures">
      <div>Required scale<b>{qty(r.scale)} {r.basis}{Number(r.scale)===1 || r.basis==="sheep" ? "" : "s"}</b></div>
      <div>Usable output<b>{qty(r.output)} {units(p)}</b></div>
      <div>Total cost<b>{cash(r.cost)}</b></div>
      <div>Revenue<b>{cash(r.revenue)}</b></div>
      <div>Estimated profit<b>{cash(r.profit)}</b></div>
      <div>Break-even price<b>{cash(r.break_even)} / {single(p)}</b></div>
    </div>
    <p>Costs include {cash(r.variable)} in production inputs, {cash(i.fixed)} in fixed costs and {cash(i.transport)} for transport.</p>
    <p>Assumes {qty(i.target)} {units(p)} sold at {cash(i.price)} per {single(p)}. Extra output of {qty(r.surplus)} {units(p)} earns no revenue here.</p>
    <div className="riskCase">
      <strong>Downside profit · {cash(r.downside)}</strong>
      <p>With 20% less output and a 10% lower price, estimated sales fall to at most {qty(r.downside_sales)} {units(p)}. Costs stay the same.</p>
    </div>
  </section>;
}

export default function Planning({api, open}:{
  api:(path:string,body?:object)=>Promise<any>; open:(tab:string)=>void;
}) {
  const [book, set] = useState<Book>();
  const [site, choose] = useState("");
  const [code, product] = useState("EGG");
  const [version, bump] = useState(0);
  const [draft, edit] = useState<Plan>();
  const [preview, show] = useState<Preview>();
  const [busy, lock] = useState(false);
  const [message, tell] = useState("");
  useEffect(() => {
    let live=true;
    api("planning").then((b:Book) => {
      if (live) { set(b); choose(b.sites[0]?.id ?? ""); }
    }).catch(e => { if (live) tell(String(e)); });
    return () => { live=false; };
  },[]);
  if (!book) return <article role="status">{message || "Loading farm plans…"}</article>;
  if (!book.sites.length) return <article>Register a farm site before planning. <button onClick={()=>open("Farm")}>Go to Farm</button></article>;
  const p = book.products.find(x=>x.code===code)!;
  const prior = book.recent.find(x=>x.code===code && x.site===site);
  const markets = book.markets.filter(x=>x.code===code);
  const unit = units(p);
  const base = draft?.inputs;
  const costField = (label:string, name:"price"|"cost_per_input"|"fixed"|"transport") =>
    <label>{label}<input name={name} type="number" required min={name==="price" ? "0.01" : "0"}
      step="0.01" defaultValue={base ? base[name]/100 : name==="price" ? "" : 0} /></label>;
  async function calculate(e:FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const data = new FormData(e.currentTarget);
    const field = (key:string) => String(data.get(key));
    const minor = (key:string) => Math.round(Number(data.get(key))*100);
    const inputs = {site,code,name:field("name"),days:Number(field("days")),target:field("target"),
      gross_yield:field("gross_yield"),loss_percent:field("loss_percent"),price:minor("price"),
      cost_per_input:minor("cost_per_input"),fixed:minor("fixed"),transport:minor("transport")};
    lock(true); tell(""); show(undefined);
    try {
      const result = await api("planning/preview",inputs);
      show({inputs,result,request:crypto.randomUUID()});
    } catch(e) { tell(String(e)); } finally { lock(false); }
  }
  async function save(v:Preview) {
    lock(true); tell("");
    try {
      await api("planning",{...v.inputs,request_id:v.request});
      set(await api("planning")); show(undefined); tell("Scenario saved.");
    } catch(e) { tell(String(e)); } finally { lock(false); }
  }
  function reset(next?:Plan) {
    bump(v=>v+1); edit(next); show(undefined); tell("");
    if (next) { choose(next.inputs.site); product(next.inputs.code); }
  }
  return <fieldset className="planner" disabled={busy}>
    <article>
      <h3>Plan one production period</h3>
      <p>Use your own assumptions. Saving a scenario leaves stock, orders and accounting unchanged.</p>
      <div className="grid">
        <label>Planning site<select value={site} onChange={e=>{reset();choose(e.target.value);}}>
          {book.sites.map(s=><option key={s.id} value={s.id}>{s.name}</option>)}
        </select></label>
        <label>Plan product<select value={code} onChange={e=>{reset();product(e.target.value);}}>
          {book.products.map(x=><option key={x.code} value={x.code}>{x.name}</option>)}
        </select></label>
      </div>
      <div className="planContext">
        <strong>Site output · 28 days through {book.through}</strong>
        <p>{prior ? qty(prior.usable)+" "+unit+" usable across "+prior.days+" recorded days." : "No production records for this product in this period."}</p>
        <strong>Markets to check · week of {book.week}</strong>
        {markets.length ? markets.map(m=><p key={m.district}>
          {m.district} · {qty(m.gap)} {unit} more requested than offered · median asking price M{qty(m.price)} per {single(p)}
        </p>) : <p>No reviewed positive survey gaps this week.</p>}
        <small>Weekly survey gaps are not orders. Check buyers and transport before setting your sales target.</small>
        <button onClick={()=>open("Market intelligence")}>Compare district prices</button>
      </div>
      <form key={version} onSubmit={calculate} onChange={()=>{show(undefined);tell("");}}>
        <div className="grid">
          <label>Scenario name<input name="name" required maxLength={80} defaultValue={base?.name}/></label>
          <label>Period in days<input type="number" name="days" min="1" max="730" required defaultValue={base?.days}/></label>
          <label>Sales target ({unit})<input name="target" type="number" required min={p.unit==="each"?1:0.0001}
            step={p.unit==="each"?1:0.0001} defaultValue={base?.target}/></label>
          <label>Gross yield per {p.basis} ({unit})<input name="gross_yield" type="number" min="0.0001" step="0.0001" required defaultValue={base?.gross_yield}/></label>
          <label>Expected loss (%)<input name="loss_percent" type="number" min="0" max="99" step="0.01" defaultValue={base?.loss_percent ?? 0} required/></label>
          {costField("Selling price per "+single(p)+" (M)","price")}
          {costField("Input cost per "+p.basis+" (M)","cost_per_input")}
          {costField("Fixed costs (M)","fixed")}
          {costField("Transport costs (M)","transport")}
        </div>
        <p>Enter yield and costs for the full period, not daily rates. Include feed or seed, labour and other expenses once.</p>
        <button>Calculate scenario</button>
      </form>
      <p role="status">{busy ? "Updating…" : message}</p>
      {preview && <>
        <Results {...preview} product={p}/>
        <button onClick={()=>save(preview)}>Save scenario</button>
      </>}
    </article>
    <article>
      <h3>Compare saved scenarios</h3>
      <p>Latest 50 across this workspace. Compare similar periods and check each cost assumption.</p>
      {!book.plans.length && <p>No saved scenarios yet.</p>}
      {book.plans.map(plan=>{
        const i=plan.inputs, r=plan.result, item=book.products.find(x=>x.code===i.code)!;
        return <details key={plan.id}>
          <summary>{i.name} · {item.name} · {i.days} days · profit {cash(r.profit)} · downside {cash(r.downside)}</summary>
          <p>{book.sites.find(s=>s.id===i.site)?.name} · {qty(i.gross_yield)} {units(item)} per {r.basis} · {i.loss_percent}% loss</p>
          <Results {...plan} product={item} />
          <button onClick={()=>{reset(plan);window.scrollTo(0,0);}}>Use assumptions in a new scenario</button>
        </details>;
      })}
    </article>
  </fieldset>;
}
