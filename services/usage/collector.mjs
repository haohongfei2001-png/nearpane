const DAY = 86400000;
export const today = () => Math.floor((Date.now()+28800000)/DAY);
const respond = status => new Response(null,{status,headers:{"Cache-Control":"no-store"}});
const exact = (o,keys) => o && Object.getPrototypeOf(o)===Object.prototype &&
  Object.keys(o).sort().join(",")===keys;

export const upsert = `INSERT INTO usage_days (installation,day,first_day,build,flags)
  VALUES(?,?,?,?,?) ON CONFLICT(installation,day) DO UPDATE SET
  flags=usage_days.flags | excluded.flags, build=max(usage_days.build,excluded.build)
  WHERE excluded.first_day=usage_days.first_day AND
    (excluded.build>usage_days.build OR (excluded.flags | usage_days.flags)<>usage_days.flags)`;
export const expire = "DELETE FROM usage_days WHERE day < ?";
export function valid(p, day, builds) {
  if (!exact(p,"channel,days,first,id,v") || p.channel!=="stable" || p.v!==1 ||
      typeof p.id!=="string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(p.id) ||
      !Number.isInteger(p.first) || p.first<20000 || p.first>day ||
      !Array.isArray(p.days) || !p.days.length || p.days.length>7) return false;
  let last=day-7;
  for (const r of p.days) {
    if (!exact(r,"build,day,flags") || !Number.isInteger(r.day) || r.day<=last || r.day<p.first || r.day>day ||
        !Number.isInteger(r.flags) || r.flags<0 || r.flags>31 ||
        !Number.isInteger(r.build) || !builds.includes(String(r.build))) return false;
    last=r.day;
  }
  return true;
}
export default {
  async fetch(request, env) {
    const url=new URL(request.url);
    if (request.method!=="POST" || url.pathname!=="/v1/daily" || url.search) return respond(404);
    if (request.headers.get("content-type")!=="application/json" || request.headers.has("content-encoding"))
      return respond(415);
    const size=Number(request.headers.get("content-length"));
    if (!Number.isInteger(size) || size<=0 || size>1024) return respond(413);
    if (!env.RELEASES) return respond(503);
    // No IP in D1, rate-limit keys or application logs. Reject any non-schema field.
    let body;
    try {body=await request.json()} catch {return respond(400)}
    if (!valid(body,today(),env.RELEASES.split(","))) return respond(400);
    try {
      const bytes=await crypto.subtle.digest("SHA-256",new TextEncoder().encode(body.id));
      const key=Array.from(new Uint8Array(bytes),b=>b.toString(16).padStart(2,"0")).join("");
      if (!(await env.LIMIT.limit({key})).success) return respond(429);
      await env.DB.batch(body.days.map(r=>env.DB.prepare(upsert).bind(key,r.day,body.first,r.build,r.flags)));
      return respond(204);
    } catch { return respond(503); }
  },
  async scheduled(_,env) {
    await env.DB.prepare(expire).bind(today()-89).run();
  }
};
