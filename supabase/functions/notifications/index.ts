// SWOUF – fonction « notifications » (Supabase → Edge Functions)
// • ?action=key  : donne la clé publique à l'app
// • ?action=test : envoie une notification test à la personne connectée
// • ?action=send : envoie les rappels dont l'heure est arrivée (heure de Bruxelles ; appelé toutes les 30 minutes)
// • ?action=lost : alerte chien perdu, envoyée UNIQUEMENT aux utilisateurs du même code postal (et du même pays)
//                  qui ont allumé « Alertes chien perdu », jamais à l'auteur ; une seule fois par alerte
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
 
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};
const json = (o: unknown, s = 200) => new Response(JSON.stringify(o), { status: s, headers: { ...cors, "Content-Type": "application/json" } });
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
 
// Clés d'envoi : créées automatiquement la première fois, gardées dans le coffre-fort
async function vapid() {
  const { data } = await admin.from("app_secrets").select("v").eq("k", "vapid").maybeSingle();
  if (data?.v) return data.v as { publicKey: string; privateKey: string };
  const k = webpush.generateVAPIDKeys();
  await admin.from("app_secrets").insert({ k: "vapid", v: k });
  return k;
}
 
const errors: string[] = [];
async function pushTo(userId: string, payload: Record<string, string>) {
  const { data: subs, error } = await admin.from("push_subscriptions").select("*").eq("user_id", userId);
  if (error) { errors.push("lecture abonnements : " + error.message); console.error("SWOUF abonnements", error); }
  console.log("SWOUF envoi à", userId, "téléphones :", subs?.length ?? 0);
  let n = 0;
  for (const s of subs ?? []) {
    try {
      await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, JSON.stringify(payload), { TTL: 86400 });
      n++;
    } catch (e) {
      const err = e as { statusCode?: number; body?: string; message?: string };
      const msg = `envoi refusé (${err.statusCode ?? "?"}) ${err.body ?? err.message ?? e}`;
      errors.push(msg); console.error("SWOUF", msg);
      if (err.statusCode === 404 || err.statusCode === 410) await admin.from("push_subscriptions").delete().eq("id", s.id); // téléphone désinscrit
    }
  }
  return n;
}
 
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const action = new URL(req.url).searchParams.get("action") ?? "";
  const k = await vapid();
  webpush.setVapidDetails("mailto:swouf.app@gmail.com", k.publicKey, k.privateKey);
 
  if (action === "key") return json({ publicKey: k.publicKey });
 
  if (action === "test") {
    const jwt = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
    const { data } = await admin.auth.getUser(jwt);
    if (!data?.user) return json({ error: "connexion requise" }, 401);
    const b = await req.json().catch(() => ({}));
    errors.length = 0;
    const { count } = await admin.from("push_subscriptions").select("id", { count: "exact", head: true }).eq("user_id", data.user.id);
    const sent = await pushTo(data.user.id, { title: b.title ?? "Swouf 🐾", body: b.body ?? "Les notifications fonctionnent !", url: "./" });
    return json({ sent, phones: count ?? 0, errors });
  }
 
  if (action === "send") {
    // heure de Bruxelles (été comme hiver) : chaque rappel part à son heure (slot, en minutes après minuit)
    // 480 = 8 h · 690 = 11 h 30 · 1020 = 17 h ; la fonction est lancée toutes les 30 minutes
    const p = Object.fromEntries(new Intl.DateTimeFormat("en-CA", { timeZone: "Europe/Brussels", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23" }).formatToParts(new Date()).map((x) => [x.type, x.value]));
    const today = `${p.year}-${p.month}-${p.day}`, nowMin = Number(p.hour) * 60 + Number(p.minute);
    const { data: rows } = await admin.from("reminders").select("*").eq("send_on", today).eq("sent", false).lte("slot", nowMin + 2).limit(2000);
    if (!rows?.length) return json({ reminders: 0, sent: 0 });
    const ids = [...new Set(rows.map((r) => r.user_id))];
    const { data: profs } = await admin.from("profiles").select("id, notif_reminders").in("id", ids);
    const ok = new Set((profs ?? []).filter((p) => p.notif_reminders !== false).map((p) => p.id));
    let sent = 0;
    for (const r of rows) if (ok.has(r.user_id)) sent += await pushTo(r.user_id, { title: r.title ?? "Swouf 🐾", body: r.body ?? "", url: r.url ?? "./" });
    await admin.from("reminders").update({ sent: true }).in("id", rows.map((r) => r.id));
    await admin.from("reminders").delete().lt("send_on", new Date(Date.now() - 30 * 864e5).toISOString().slice(0, 10)); // ménage
    return json({ reminders: rows.length, sent });
  }
 
  if (action === "lost") {
    const jwt = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
    const { data } = await admin.auth.getUser(jwt);
    if (!data?.user) return json({ error: "connexion requise" }, 401);
    const b = await req.json().catch(() => ({}));
    const id = String(b.id ?? "");
    if (!/^[0-9a-f-]{36}$/i.test(id)) return json({ error: "alerte inconnue" }, 400);
    // l'alerte doit appartenir à la personne connectée, être active, pas expirée, et pas encore envoyée :
    // on la marque « envoyée » d'abord, pour qu'elle ne parte jamais deux fois
    const now = new Date().toISOString();
    const { data: a } = await admin.from("lost_alerts").update({ notified_at: now })
      .eq("id", id).eq("user_id", data.user.id).eq("active", true).is("notified_at", null).gt("expires_at", now)
      .select("id, user_id, dog_name, country, zip, place").maybeSingle();
    if (!a) return json({ error: "alerte déjà envoyée ou introuvable" }, 409);
    // destinataires : même pays, MÊME code postal, alertes allumées, pas l'auteur
    const { data: profs } = await admin.from("profiles").select("id, lang")
      .eq("country", a.country).eq("zip", a.zip).eq("notif_lost", true).neq("id", a.user_id).limit(5000);
    const txt: Record<string, { t: string; b: string }> = {
      fr: { t: `🚨 Chien perdu au ${a.zip}`, b: "Ouvre Swouf pour voir l'annonce" },
      en: { t: `🚨 Lost dog in ${a.zip}`, b: "Open Swouf to see the alert" },
      nl: { t: `🚨 Hond vermist in ${a.zip}`, b: "Open Swouf om de oproep te zien" },
    };
    errors.length = 0;
    let sent = 0;
    for (const p of profs ?? []) {
      const l = txt[p.lang as string] ?? txt.fr;
      sent += await pushTo(p.id, { title: l.t, body: `${a.dog_name}${a.place ? " · " + a.place : ""} — ${l.b}`, url: `./?perdu=${a.id}` });
    }
    return json({ people: profs?.length ?? 0, sent });
  }

  return json({ ok: true, service: "swouf-notifications" });
});