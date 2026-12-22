export const dynamic = "force-dynamic";
async function proxy(
  req: Request,
  ctx: { params: Promise<{ route: string[] }> },
) {
  const { route } = await ctx.params;
  if (route[0] !== "v1" || route.some((x) => !/^[a-z0-9_-]+$/i.test(x)))
    return new Response(null, { status: 404 });
  const base = process.env.INTERNAL_API || "http://127.0.0.1:8000";
  const upstream = await fetch(base + "/" + route.join("/"), {
    method: req.method,
    headers: {
      authorization: req.headers.get("authorization") || "",
      "content-type": "application/json",
    },
    cache: "no-store",
    redirect: "error",
    body: req.method === "POST" ? await req.text() : undefined,
  });
  return new Response(upstream.body, {
    status: upstream.status,
    headers: {
      "content-type": "application/json",
      "cache-control": "no-store",
    },
  });
}
export { proxy as GET, proxy as POST };
