"use client";
import { useEffect, useRef, useState, FormEvent } from "react";
type Language = "en" | "st";
type Guide = {
  code: string;
  content: Record<
    Language,
    { title: string; body: string; quiz: string; options: string[] }
  >;
  saved: boolean;
  complete: boolean;
};
type Ticket = { id: string; lesson: string; message: string; until: string };
type Book = {
  lessons: Guide[];
  advisers: { id: string; name: string }[];
  mine: (Ticket & { name: string; answer: string | null; state: string })[];
  inbox: (Ticket & { language: Language })[];
};
export default function Learning({
  api,
  locale,
}: {
  api: (
    path: string,
    body?: object,
  ) => Promise<Book | { result: boolean | string }>;
  locale: string;
}) {
  const [book, set] = useState<Book>(),
    [busy, lock] = useState(true),
    [message, tell] = useState(""),
    [lang, language] = useState<Language>(locale === "st" ? "st" : "en"),
    [filter, search] = useState(""),
    [saved, only] = useState(false);
  const retry = useRef({ key: "", data: "" });
  async function load(body?: object, form?: HTMLFormElement) {
    lock(true);
    tell("");
    let feedback = "";
    try {
      if (body) {
        const data = JSON.stringify(body);
        if (retry.current.data !== data)
          retry.current = { key: crypto.randomUUID(), data };
        const reply = await api("learning", {
          ...body,
          request_id: retry.current.key,
        });
        feedback =
          "result" in reply && reply.result === false
            ? "Try again. Review the example above."
            : "Saved.";
        retry.current = { key: "", data: "" };
        form?.reset();
      }
      const result = await api("learning");
      if ("lessons" in result) set(result);
      tell(feedback);
    } catch (e) {
      set(undefined);
      tell(feedback ? feedback + " Refresh lessons." : String(e));
    } finally {
      lock(false);
    }
  }
  useEffect(() => {
    void load();
  }, []);
  function send(fields: object) {
    return (e: FormEvent<HTMLFormElement>) => {
      e.preventDefault();
      const form = e.currentTarget;
      const data = new FormData(form);
      void load(
        {
          ...fields,
          ...Object.fromEntries(data),
          ...(data.has("consent") ? { consent: true } : {}),
        },
        form,
      );
    };
  }
  const list = book?.lessons.filter((g) => {
    const c = g.content[lang];
    return (
      (!saved || g.saved) &&
      (c.title + " " + c.body)
        .toLowerCase()
        .includes(filter.trim().toLowerCase())
    );
  });
  function title(t: Ticket) {
    return book?.lessons.find((g) => g.code === t.lesson)?.content[lang].title;
  }
  return (
    <fieldset className="livestock production" disabled={busy}>
      <div className="row">
        <h2>Farmer knowledge centre</h2>
        <button onClick={() => load()}>Refresh lessons</button>
      </div>
      <p role="status">{busy ? "Loading…" : message}</p>
      {book && (
        <>
          <p>
            {book.lessons.filter((g) => g.complete).length} of{" "}
            {book.lessons.length} lessons completed ·{" "}
            {book.lessons.filter((g) => g.saved).length} saved
          </p>
          <div className="grid">
            <label>
              Lesson language
              <select
                value={lang}
                onChange={(e) => language(e.target.value as Language)}
              >
                <option value="en">English</option>
                <option value="st">Sesotho</option>
              </select>
            </label>
            <label>
              Search lessons
              <input
                type="search"
                value={filter}
                onChange={(e) => search(e.target.value)}
              />
            </label>
            <button aria-pressed={saved} onClick={() => only(!saved)}>
              {saved ? "Show all lessons" : "Saved only"}
            </button>
          </div>
          {!list?.length && <p>No matching lessons.</p>}
          {list?.map((g) => {
            const c = g.content[lang];
            return (
              <article key={g.code}>
                <div className="row">
                  <h3 lang={lang}>{c.title}</h3>
                  <button
                    aria-pressed={g.saved}
                    onClick={() =>
                      load({
                        action: "bookmark",
                        lesson: g.code,
                        saved: !g.saved,
                      })
                    }
                  >
                    {g.saved ? "Remove bookmark" : "Save lesson"}
                  </button>
                </div>
                <p lang={lang}>{c.body}</p>
                {g.complete ? (
                  <strong>Lesson completed</strong>
                ) : (
                  <div lang={lang}>
                    <strong>{c.quiz}</strong>
                    <div className="row">
                      {c.options.map((option, choice) => (
                        <button
                          key={choice}
                          onClick={() =>
                            load({ action: "quiz", lesson: g.code, choice })
                          }
                        >
                          {option}
                        </button>
                      ))}
                    </div>
                  </div>
                )}
                {book.advisers.length > 0 && (
                  <details>
                    <summary>Ask an extension adviser</summary>
                    <form
                      key={lang}
                      onSubmit={send({
                        action: "ask",
                        lesson: g.code,
                        language: lang,
                      })}
                    >
                      <label>
                        Extension adviser
                        <select name="adviser" required defaultValue="">
                          <option value="">Choose an adviser</option>
                          {book.advisers.map((a) => (
                            <option key={a.id} value={a.id}>
                              {a.name}
                            </option>
                          ))}
                        </select>
                      </label>
                      <label>
                        Your question
                        <input required name="message" maxLength={500} />
                      </label>
                      <p>
                        Use fictional examples only. Leave out names, contact
                        details and locations.
                      </p>
                      <label>
                        <input
                          style={{ width: "auto" }}
                          type="checkbox"
                          required
                          name="consent"
                        />{" "}
                        Share my question, lesson and language with this adviser
                        for up to 30 days or until answered or withdrawn.
                      </label>
                      <button>Send question</button>
                    </form>
                  </details>
                )}
              </article>
            );
          })}
          {!book.advisers.length && (
            <p>
              No extension advisers available. You can still study and save
              lessons.
            </p>
          )}
          <h3>My questions</h3>
          {!book.mine.length && <p>No questions yet.</p>}
          {book.mine.map((t) => (
            <article key={t.id}>
              <strong>
                {title(t)} · {t.name} · {t.state}
              </strong>
              <p>{t.message}</p>
              {t.answer ? (
                <p>Reply — {t.answer}</p>
              ) : (
                ["Pending", "Unavailable"].includes(t.state) && (
                  <>
                    <p>Access ends {new Date(t.until).toLocaleString()}</p>
                    <button
                      onClick={() => load({ action: "withdraw", ticket: t.id })}
                    >
                      Withdraw question
                    </button>
                  </>
                )
              )}
            </article>
          ))}
          {book.inbox.length > 0 && <h3>Adviser inbox</h3>}
          {book.inbox.map((t) => (
            <article key={t.id}>
              <strong>
                {title(t)} · {t.language === "st" ? "Sesotho" : "English"}
              </strong>
              <p>{t.message}</p>
              <p>Access ends {new Date(t.until).toLocaleString()}</p>
              <form onSubmit={send({ action: "answer", ticket: t.id })}>
                <label>
                  Adviser reply
                  <input name="message" required maxLength={500} />
                </label>
                <button>Send reply</button>
              </form>
            </article>
          ))}
        </>
      )}
    </fieldset>
  );
}
