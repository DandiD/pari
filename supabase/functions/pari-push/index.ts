// Pari: notifiche push quando qualcuno aggiunge una spesa.
//
// GET  /functions/v1/pari-push                                 →  { publicKey }   chiave VAPID pubblica per iscriversi
// POST /functions/v1/pari-push  { group, expense }             →  { sent }        avvisa i membri coinvolti nella spesa
//
// La pagina chiama la POST subito dopo aver salvato una spesa nuova. La funzione non si fida di quello che le arriva:
// rilegge la spesa dal database e la notifica solo se è stata creata negli ultimi 10 minuti e solo una volta
// (tabella push_sent). Avvisa chi ha pagato e chi la divide, tranne chi l'ha inserita; chi l'ha inserita è
// riconosciuto sia dal membro scelto ("addedBy") sia dal dispositivo (stessa chiave che firma le spese).
//
// Segreti da impostare (Edge Functions → Secrets), generati con `npx web-push generate-vapid-keys`:
//   VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY, VAPID_SUBJECT (es. mailto:tuo@indirizzo.it)
// SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY ci sono già in ogni Edge Function.
//
// Deploy senza verifica JWT (la chiave pubblicabile di Pari non è un JWT):
//   supabase functions deploy pari-push --no-verify-jwt

import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "apikey, authorization, content-type, x-client-info",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status,
  headers: { ...CORS, "Content-Type": "application/json", "Cache-Control": "no-store" },
});

const PUB = Deno.env.get("VAPID_PUBLIC_KEY") ?? "";
const PRIV = Deno.env.get("VAPID_PRIVATE_KEY") ?? "";
const SUBJECT = Deno.env.get("VAPID_SUBJECT") ?? "mailto:docdandi@gmail.com";
if (PUB && PRIV) webpush.setVapidDetails(SUBJECT, PUB, PRIV);

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const FRESH_MS = 10 * 60 * 1000;
// Valute senza decimali negli importi di Pari (come CURRENCIES in index.html)
const ZERO_DIGITS = new Set(["KRW", "JPY", "TWD", "VND", "IDR"]);

type Member = { id: string; name: string };
type Expense = { kind?: string; title?: string; amount: number; payer: string; mode?: string;
  parts?: Record<string, number>; addedBy?: string };

function money(cur: string, minor: number) {
  const dig = ZERO_DIGITS.has(cur) ? 0 : 2;
  try {
    return new Intl.NumberFormat("it-IT", { style: "currency", currency: cur, currencyDisplay: "narrowSymbol",
      minimumFractionDigits: dig, maximumFractionDigits: dig }).format(minor / 10 ** dig);
  } catch {
    return `${(minor / 10 ** dig).toFixed(dig)} ${cur}`;
  }
}

// Stessa divisione di sharesOf/allocate in index.html: centesimi interi, i resti ai primi in ordine
function shares(e: Expense, members: Member[]): Record<string, number> {
  const order = members.map((m) => m.id);
  const parts = e.parts ?? {};
  const ids = Object.keys(parts).filter((k) => Number(parts[k]) > 0)
    .sort((a, b) => order.indexOf(a) - order.indexOf(b));
  const out: Record<string, number> = {};
  if (e.mode === "exact") { ids.forEach((k) => out[k] = Math.round(Number(parts[k]))); return out; }
  const w = ids.map((k) => [k, e.mode === "equal" ? 1 : Number(parts[k])] as const);
  const sum = w.reduce((a, [, x]) => a + x, 0);
  if (!(sum > 0)) return out;
  let assigned = 0;
  const rem: [string, number, number][] = [];
  w.forEach(([m, x], i) => { const v = e.amount * x / sum, f = Math.floor(v); out[m] = f; assigned += f; rem.push([m, v - f, i]); });
  rem.sort((a, b) => b[1] - a[1] || a[2] - b[2]);
  for (let left = e.amount - assigned, i = 0; left > 0; left--, i++) out[rem[i % rem.length][0]]++;
  return out;
}

const firstName = (s: string) => s.trim().split(/\s+/)[0] || s;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  if (!PUB || !PRIV) return json({ error: "not_configured" }, 503);
  if (req.method === "GET") return new Response(JSON.stringify({ publicKey: PUB }), {
    headers: { ...CORS, "Content-Type": "application/json", "Cache-Control": "public, max-age=3600" },
  });
  if (req.method !== "POST") return json({ error: "method" }, 405);

  let gid = "", eid = "";
  try {
    const b = await req.json();
    gid = String(b?.group ?? ""); eid = String(b?.expense ?? "");
  } catch { /* sotto */ }
  if (!/^[A-Za-z0-9]{20,64}$/.test(gid) || !/^[A-Za-z0-9_-]{4,40}$/.test(eid)) return json({ error: "bad_request" }, 400);

  const { data: row, error: e1 } = await db.from("expenses")
    .select("body, author_hash, created_at").eq("group_id", gid).eq("id", eid).maybeSingle();
  if (e1) { console.error(e1); return json({ error: "db" }, 500); }
  if (!row) return json({ error: "not_found" }, 404);
  if (!row.created_at || Date.now() - Date.parse(row.created_at) > FRESH_MS) return json({ sent: 0, skipped: "old" });
  const e = row.body as Expense;
  if (e.kind === "settle") return json({ sent: 0, skipped: "settle" });

  // Una volta sola per spesa
  const { error: e2 } = await db.from("push_sent").insert({ group_id: gid, expense_id: eid });
  if (e2) {
    if (e2.code === "23505") return json({ sent: 0, skipped: "done" });
    console.error(e2); return json({ error: "db" }, 500);
  }

  const { data: g, error: e3 } = await db.from("groups").select("name, members, currency").eq("id", gid).maybeSingle();
  if (e3 || !g) { console.error(e3); return json({ error: "db" }, 500); }
  const members = (g.members ?? []) as Member[];
  const name = (id?: string) => members.find((m) => m.id === id)?.name ?? "";
  const cur = typeof g.currency === "string" && /^[A-Z]{3}$/.test(g.currency) ? g.currency : "EUR";

  const sh = shares(e, members);
  const involved = new Set([e.payer, ...Object.keys(sh).filter((k) => sh[k] > 0)]);
  if (e.addedBy) involved.delete(e.addedBy);
  if (!involved.size) return json({ sent: 0 });

  const { data: subs, error: e4 } = await db.from("push_subs")
    .select("endpoint, member_id, p256dh, auth, author_hash").eq("group_id", gid).in("member_id", [...involved]);
  if (e4) { console.error(e4); return json({ error: "db" }, 500); }

  const who = firstName(name(e.addedBy) || name(e.payer) || "Qualcuno");
  const title = (e.title ?? "").trim() || "una spesa";
  const targets = (subs ?? []).filter((s) => !(row.author_hash && s.author_hash === row.author_hash));

  const results = await Promise.allSettled(targets.map(async (s) => {
    const mine = sh[s.member_id] ?? 0;
    const paid = s.member_id === e.payer ? "Hai pagato tu" : `Ha pagato ${firstName(name(e.payer) || "un ex membro")}`;
    const text = `${who} ha aggiunto "${title}", ${money(cur, e.amount)}. ${paid}`
      + (mine > 0 ? `: la tua parte è ${money(cur, mine)}.` : ", tu non sei nella divisione.");
    const payload = JSON.stringify({ title: g.name, body: text, group: gid, tag: `${gid}:${eid}` });
    try {
      await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, payload,
        { TTL: 60 * 60 * 24, urgency: "normal" });
    } catch (err) {
      const code = (err as { statusCode?: number }).statusCode;
      // Iscrizione scaduta o revocata dal browser: via dal database
      if (code === 404 || code === 410) await db.from("push_subs").delete().eq("group_id", gid).eq("endpoint", s.endpoint);
      else console.error("push", code, (err as Error).message);
      throw err;
    }
  }));
  return json({ sent: results.filter((r) => r.status === "fulfilled").length, of: targets.length });
});
