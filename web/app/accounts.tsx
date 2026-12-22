import { useState, FormEvent } from "react";
export type Profile = {
  id: string;
  name: string;
  email: string;
  current: string;
  role: string;
  locale: string;
  workspaces: { id: string; name: string; role: string }[];
  team:
    { id: string; name: string; role: string; site: string | null }[] | null;
  pending: { id: string; name: string; role: string; expires: string }[] | null;
};
type Values = Record<string, string>;
function values(e: FormEvent<HTMLFormElement>) {
  e.preventDefault();
  return Object.fromEntries(new FormData(e.currentTarget)) as Values;
}
function password(name = "password", fresh = true) {
  return (
    <label>
      {fresh ? "New password" : "Password"}
      <input
        type="password"
        name={name}
        autoComplete={fresh ? "new-password" : "current-password"}
        required
        minLength={15}
        maxLength={128}
      />
      {fresh && <small>Use 15 to 128 characters.</small>}
    </label>
  );
}
export function Entry({
  submit,
  busy,
  notice,
}: {
  submit: (mode: string, v: Values) => void;
  busy: boolean;
  notice: React.ReactNode;
}) {
  const [mode, change] = useState("login");
  const modes: Record<string, string> = {
    login: "Sign in",
    register: "Create account",
    recover: "Reset password",
    demo: "Demo pass",
  };
  return (
    <>
      <form key={mode} onSubmit={(e) => submit(mode, values(e))}>
        <h2>{modes[mode]}</h2>
        <fieldset disabled={busy} className="accountFields">
          {mode === "register" && (
            <>
              <label>
                Your name
                <input
                  name="name"
                  autoComplete="name"
                  maxLength={100}
                  required
                />
              </label>
              <label>
                Start as
                <select name="kind">
                  <option value="farmer">Farmer · manage a farm</option>
                  <option value="buyer">
                    Buyer · shop or join a farm team
                  </option>
                </select>
              </label>
              <label>
                Workspace name
                <input
                  name="workspace"
                  placeholder="e.g. Peka Growers"
                  required
                  maxLength={100}
                />
              </label>
            </>
          )}
          {mode === "demo" ? (
            <label>
              Private demo pass
              <input type="password" name="pass" autoComplete="off" required />
            </label>
          ) : (
            <>
              <label>
                Email
                <input
                  name="email"
                  type="email"
                  autoComplete="username"
                  required
                />
              </label>
              {mode === "recover" && (
                <label>
                  Recovery code
                  <input
                    name="recovery_code"
                    autoComplete="off"
                    type="password"
                    required
                  />
                </label>
              )}
              {password("password", mode !== "login")}
            </>
          )}
          <button>{mode === "demo" ? "Continue" : modes[mode]}</button>
        </fieldset>
        {notice}
        <div className="links">
          {Object.entries(modes)
            .filter(([k]) => k !== mode)
            .map(([k, title]) => (
              <button
                key={k}
                disabled={busy}
                type="button"
                onClick={() => change(k)}
              >
                {title}
              </button>
            ))}
        </div>
        <small>
          Pilot only. Use sample details and a unique test password. No
          verification email is sent.
        </small>
      </form>
    </>
  );
}
export function Recovery({ code, done }: { code: string; done: () => void }) {
  return (
    <div className="recovery">
      <h2>Save your recovery code</h2>
      <p>
        Keep this code private. It can reset your password once. It won’t be
        shown again.
      </p>
      <code>{code}</code>
      <button onClick={done}>I saved the code</button>
    </div>
  );
}
export function Account({
  p,
  sites,
  command,
}: {
  p: Profile;
  sites: Record<string, string | number>[];
  command: (path: string, body: object) => Promise<string | undefined>;
}) {
  const [invite, save] = useState(""),
    [role, choose] = useState("worker");
  return (
    <>
      <article>
        <span>
          {p.role} · {p.email}
        </span>
        <h2>{p.name}</h2>
        <p>
          Share this account ID privately with a farm owner to request access.
        </p>
        <code>{p.id}</code>
        <form
          className="grid"
          onSubmit={(e) => command("account/profile", values(e))}
        >
          <label>
            Display name
            <input required maxLength={100} name="name" defaultValue={p.name} />
          </label>
          <label>
            Preferred language
            <select name="locale" defaultValue={p.locale}>
              <option value="en">English</option>
              <option value="st">Sesotho</option>
            </select>
          </label>
          <button>Update profile</button>
        </form>
      </article>
      <article>
        <h3>My workspaces</h3>
        {p.workspaces.map((w) => (
          <div className="member" key={w.id}>
            <b>
              {w.name} · {w.role}
            </b>
            {w.id === p.current ? (
              <small>Current</small>
            ) : (
              <button
                onClick={() => command("account/switch", { workspace: w.id })}
              >
                Switch workspace
              </button>
            )}
          </div>
        ))}
        <form
          className="grid"
          onSubmit={async (e) => {
            const form = e.currentTarget;
            await command("team/accept", values(e));
            form.reset();
          }}
        >
          <label>
            Private invitation code
            <input required type="password" name="code" autoComplete="off" />
          </label>
          <button>Join workspace</button>
        </form>
      </article>
      {p.role === "owner" && (
        <article>
          <h3>Farm team</h3>
          <p>
            Managers can manage all farm sites, stock and orders. Workers can
            record production at one site.
          </p>
          <form
            className="grid"
            onSubmit={async (e) => {
              const v = values(e);
              save("");
              const code = await command("team/invite", v);
              if (code) save(code);
            }}
          >
            <label>
              Recipient account ID
              <input required name="recipient" />
            </label>
            <label>
              Access
              <select
                name="role"
                value={role}
                onChange={(e) => choose(e.target.value)}
              >
                <option value="worker">Site worker</option>
                <option value="manager">Farm manager</option>
              </select>
            </label>
            {role === "worker" && (
              <label>
                Assigned farm
                <select required name="site">
                  {sites.length === 0 && (
                    <option value="">Register a farm first</option>
                  )}
                  {sites.map((s) => (
                    <option key={s.id} value={s.id}>
                      {s.name}
                    </option>
                  ))}
                </select>
              </label>
            )}
            <button>Create invitation</button>
          </form>
          {invite && (
            <div>
              <p>
                Give this single-use code only to the intended person. It
                expires after 24 hours.
              </p>
              <code>{invite}</code>
              <button onClick={() => save("")}>Hide code</button>
            </div>
          )}
          {p.pending?.map((i) => (
            <div className="member" key={i.id}>
              <b>
                {i.name} · {i.role} · pending
              </b>
              <button
                onClick={() => {
                  save("");
                  command("team/invite/" + i.id + "/remove", {});
                }}
              >
                Cancel invitation
              </button>
            </div>
          ))}
          {p.team?.map((m) => (
            <div className="member" key={m.id}>
              <b>
                {m.name} · {m.role} {m.site}
              </b>
              <button
                onClick={() => {
                  if (confirm("Remove access for " + m.name + "?"))
                    command("team/member/" + m.id + "/remove", {});
                }}
              >
                Remove access
              </button>
            </div>
          ))}
        </article>
      )}
      <details>
        <summary>Change password</summary>
        <p>
          This signs you out on every device and replaces your recovery code.
        </p>
        <form
          className="grid"
          onSubmit={(e) => command("auth/password", values(e))}
        >
          {password("current", false)}
          {password()}
          <button>Change password</button>
        </form>
      </details>
    </>
  );
}
