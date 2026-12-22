import { Score, type Rating } from "./reviews";
type Line = {
  offer: string;
  area: string;
  km: number;
  price: number;
  packs: number;
};

export type Pickup = {
  area: string;
  checkout: string;
  pack: string;
  size: number;
  unit: string;
};

export type Plan = {
  strategy: "price" | "distance";
  token: string;
  grade: string | null;
  pack: string;
  size: string;
  unit: string;
  total: number;
  lines: Line[];
  ratings: Record<string, Rating | null>;
};

export type SplitSearch = {
  query: Record<string, FormDataEntryValue>;
  plans: Plan[];
  requestId: string;
};

const money = (minor: number) => "M" + (minor / 100).toFixed(2);

export default function NearbyPlans({
  search,
  reserve,
}: {
  search: SplitSearch;
  reserve: (token: string) => void;
}) {
  if (!search.plans.length) return null;
  const packs = Number(search.query.packs);
  return (
    <section aria-label="Combined pickup options">
      <h3>Combine nearby offers</h3>
      <p>
        Each pickup is within {Number(search.query.metres) / 1000} km of your
        search point. Distances are straight lines. Travel costs are excluded.
      </p>
      {search.plans.map((plan) => (
        <article className="pickupPlan" key={plan.token}>
          <span>
            {plan.strategy === "price" ? "Lowest price first" : "Nearest pickup first"}
            {" · "}{plan.lines.length} offers
          </span>
          <h3>
            {packs} × {plan.pack} of {Number(plan.size)} {plan.unit} · {money(plan.total)}
          </h3>
          <p>
            {String(search.query.product)} · {plan.grade || "Grade unspecified"}
          </p>
          {plan.lines.map((line) => (
            <div className="lotLine" key={line.offer}>
              <div>
                <strong>{line.area}</strong> · {Number(line.km).toFixed(1)} km
                <Score value={plan.ratings?.[line.offer]} />
                <div>{line.packs} packs × {money(line.price)}</div>
              </div>
              <strong>{money(line.packs * line.price)}</strong>
            </div>
          ))}
          <p>
            All packs are held together or none are. Each offer becomes a
            separate order with its own confirmation and collection.
          </p>
          <button onClick={() => reserve(plan.token)}>
            Reserve all {packs} packs · {money(plan.total)}
          </button>
        </article>
      ))}
    </section>
  );
}
