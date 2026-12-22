"use client";
import { useRef, useState } from "react";
const groups = [
  ["Workspace", "Overview", "Farm", "Production", "Land", "Crops", "Weather"],
  ["Animals & advice", "Livestock", "Animal health", "Soil tests", "Learn"],
  ["Trade", "Market", "Market intelligence", "Orders", "Cooperatives", "Logistics", "Finance"],
  [
    "Management",
    "Accounting",
    "Workforce",
    "Machinery",
    "Production planner",
    "Insights",
    "Districts",
  ],
];
const keywords: Record<string, string> = {
  Farm: "register sites stock lots inventory",
  Production: "eggs milk maize harvest flocks hens chickens",
  Land: "fields mapping boundary",
  Crops: "planting harvest forecast maize",
  Weather: "rain alerts",
  Livestock: "passports auctions sales ownership",
  "Animal health": "veterinary doctor medication pharmacy clinic visits",
  "Soil tests": "laboratory adviser",
  Learn: "guides education Sesotho extension",
  Market: "nearby eggs trays maize buyer",
  "Market intelligence": "prices trends demand supply gaps opportunities",
  Orders: "collect reservations",
  Cooperatives: "split pooled bulk purchase trays",
  Logistics: "transport hire rentals delivery",
  Finance: "loans insurance payments",
  Accounting: "expenses budgets income",
  Workforce: "employees wages payroll payslips attendance",
  Machinery: "tractors equipment fuel breakdown",
  "Production planner": "yield sales target costs break even profit scenario",
  Insights: "research consent forecast",
  Districts: "statistics survey price",
};
export default function Navigation({
  tabs,
  current,
  busy,
  open,
}: {
  tabs: string[];
  current: string;
  busy: boolean;
  open: (x: string) => void;
}) {
  const modal = useRef<HTMLDialogElement>(null);
  const [query, search] = useState("");
  const sections = groups
    .map(([group, ...items]) => ({
      group,
      items: items.filter(
        (x) =>
          tabs.includes(x) &&
          (x + " " + (keywords[x] ?? ""))
            .toLowerCase()
            .includes(query.trim().toLowerCase()),
      ),
    }))
    .filter((x) => x.items.length);
  function choose(x: string) {
    modal.current?.close();
    search("");
    open(x);
  }
  const menu = (
    <nav className="moduleList" aria-label="Workspace modules">
      <input
        type="search"
        aria-label="Find a module"
        placeholder="Find a module"
        value={query}
        onChange={(e) => search(e.target.value)}
      />
      {!sections.length && <p>No matching modules.</p>}
      {sections.map(({ group, items }) => (
        <div key={group}>
          <span>{group}</span>
          {items.map((x) => (
            <button
              key={x}
              disabled={busy}
              aria-current={current === x ? "page" : undefined}
              onClick={() => choose(x)}
            >
              {x}
            </button>
          ))}
        </div>
      ))}
    </nav>
  );
  return (
    <>
      <aside className="moduleRail">{menu}</aside>
      <button
        className="moduleToggle"
        aria-haspopup="dialog"
        disabled={busy}
        onClick={() => {
          search("");
          modal.current?.showModal();
        }}
      >
        Modules
      </button>
      <dialog
        className="moduleDrawer"
        aria-label="Choose a module"
        ref={modal}
        onClose={() => search("")}
      >
        <div className="row">
          <strong>iFarm</strong>
          <button onClick={() => modal.current?.close()}>Close menu</button>
        </div>
        {menu}
      </dialog>
    </>
  );
}
