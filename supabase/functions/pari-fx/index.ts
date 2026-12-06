// Pari: cambio del circuito della carta (Mastercard o Visa) per una valuta e un giorno.
// GET /functions/v1/pari-fx?src=mc|visa&from=KRW&to=EUR&date=2026-12-04  →  { rate, src, date }
// rate = euro (to) per 1 unità di from, senza commissioni della banca.
//
// Legge gli stessi dati dei calcolatori pubblici di Mastercard e Visa. Non sono API documentate: possono cambiare
// o rifiutare richieste che non arrivano da un browser. Ogni tasso viene confrontato con quello BCE dello stesso giorno
// e scartato se si discosta più del 5%. Se il circuito non risponde la funzione dà 502 e l'app usa il cambio BCE.
//
// Deploy senza verifica JWT (la chiave pubblicabile di Pari non è un JWT):
//   supabase functions deploy pari-fx --no-verify-jwt

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "apikey, authorization, content-type, x-client-info",
  "Access-Control-Allow-Methods": "GET, OPTIONS",
};
const BROWSER = {
  "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36",
  "Accept": "application/json, text/plain, */*",
  "Accept-Language": "it-IT,it;q=0.9,en;q=0.8",
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status,
  headers: { ...CORS, "Content-Type": "application/json", "Cache-Control": status === 200 ? "public, max-age=21600" : "no-store" },
});

async function getJson(url: string, headers: Record<string, string> = {}) {
  const r = await fetch(url, { headers, signal: AbortSignal.timeout(7000) });
  if (!r.ok) throw new Error(`${new URL(url).host} ${r.status}`);
  return await r.json();
}

async function ecb(from: string, to: string, date: string): Promise<number> {
  const j = await getJson(`https://api.frankfurter.dev/v1/${date}?base=${from}&symbols=${to}`);
  const x = Number(j?.rates?.[to]);
  if (!(x > 0)) throw new Error("ecb");
  return x;
}

async function mastercard(from: string, to: string, date: string): Promise<number> {
  const j = await getJson(
    `https://www.mastercard.us/settlement/currencyrate/conversion-rate?fxDate=${date}&transCurr=${from}&crdhldBillCurr=${to}&bankFee=0&transAmt=1`,
    { ...BROWSER, Referer: "https://www.mastercard.us/en-us/personal/get-support/convert-currency.html" },
  );
  // 1 transCurr = conversionRate crdhldBillCurr
  return Number(j?.data?.conversionRate);
}

async function visa(from: string, to: string, date: string): Promise<number[]> {
  const [y, m, d] = date.split("-");
  const us = encodeURIComponent(`${m}/${d}/${y}`);
  const j = await getJson(
    `https://www.visa.co.uk/cmsapi/fx/rates?amount=1&fee=0&utcConvertedDate=${us}&exchangedate=${us}&fromCurr=${to}&toCurr=${from}`,
    { ...BROWSER, Referer: "https://www.visa.co.uk/support/consumer/travel-support/exchange-rate-calculator.html" },
  );
  // Il verso del tasso nella risposta di Visa non è documentato: restituisce i candidati, sceglie il confronto con la BCE
  const o = j?.originalValues ?? j ?? {};
  return [o.fxRateVisa, o.fxRateWithAdditionalFee, j?.fxRateVisa, j?.conversionRate]
    .map(Number).filter((x) => x > 0).flatMap((x) => [x, 1 / x]);
}

const prevDay = (date: string) => new Date(Date.parse(date + "T12:00:00Z") - 864e5).toISOString().slice(0, 10);

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  const q = new URL(req.url).searchParams;
  const src = q.get("src") ?? "", from = q.get("from") ?? "", to = q.get("to") ?? "EUR";
  let date = q.get("date") ?? new Date().toISOString().slice(0, 10);
  if (!["mc", "visa"].includes(src) || !/^[A-Z]{3}$/.test(from) || !/^[A-Z]{3}$/.test(to) || !/^\d{4}-\d{2}-\d{2}$/.test(date)) {
    return json({ error: "bad_request" }, 400);
  }
  const today = new Date().toISOString().slice(0, 10);
  if (date > today) date = today;

  // I circuiti pubblicano i tassi del giorno in ritardo: se mancano, il giorno prima
  for (const d of [date, prevDay(date)]) {
    try {
      const ref = await ecb(from, to, d);
      const cands = src === "mc" ? [await mastercard(from, to, d)] : await visa(from, to, d);
      const rate = cands.find((x) => x > 0 && Math.abs(x / ref - 1) < 0.05);
      if (rate) return json({ rate, src, date: d });
    } catch (e) {
      console.log(`pari-fx ${src} ${from}->${to} ${d}: ${(e as Error).message}`);
    }
  }
  return json({ error: "unavailable" }, 502);
});
