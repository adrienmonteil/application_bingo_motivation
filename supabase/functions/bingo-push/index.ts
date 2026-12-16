// Squadingo : fonction Edge « bingo-push ».
// Appelée par la base (déclencheur bingo_ticks_push) quand un joueur valide des cases.
// Envoie une notification aux autres joueurs du bingo (et à l'hôte) qui les ont activées.
// Secret à définir dans Supabase > Edge Functions > Secrets : VAPID_KEYS (JSON {publicKey, privateKey} en JWK).
// Facultatif : SITE_URL (adresse du site), VAPID_CONTACT (mailto: ou https://).
// « Verify JWT » doit être désactivé : la fonction ne fait confiance qu'à la base (cases récentes, pas encore notifiées).
import { createClient } from "npm:@supabase/supabase-js@2";
import * as webpush from "jsr:@negrel/webpush@0.5.0";

const SITE = Deno.env.get("SITE_URL") || "https://adrienmonteil.github.io/application_bingo_motivation/";
const CONTACT = Deno.env.get("VAPID_CONTACT") || SITE;
// Clé d'administration injectée par Supabase (nouveau format en priorité, ancien en secours)
const secretKey = (() => {
  try {
    const k = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}");
    const v = k.default || Object.values(k)[0];
    if (v) return String(v);
  } catch { /* format inattendu */ }
  return Deno.env.get("SUPABASE_SECRET_KEY") || Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
})();
const db = createClient(Deno.env.get("SUPABASE_URL")!, secretKey, {
  auth: { persistSession: false },
});
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "POST" }, 405);
  let player = "", cells: number[] = [];
  try {
    const b = await req.json();
    player = String(b.player || "");
    cells = (Array.isArray(b.cells) ? b.cells : []).map(Number).filter((n: number) => Number.isInteger(n) && n >= 0 && n < 36).slice(0, 36);
  } catch { return json({ error: "body" }, 400); }
  if (!/^[0-9a-f-]{36}$/.test(player) || !cells.length) return json({ error: "body" }, 400);

  const { data: p } = await db.from("bingo_players").select("id,bingo_id,name,ticks").eq("id", player).maybeSingle();
  if (!p) return json({ sent: 0 });
  // Seulement les cases réellement validées il y a moins de 10 minutes
  const now = Date.now();
  const fresh = cells
    .map((c) => ({ c, at: Number(p.ticks?.[c]?.at) || 0 }))
    .filter((x) => x.at && now - x.at < 10 * 60_000 && x.at - now < 5 * 60_000);
  if (!fresh.length) return json({ sent: 0 });
  // Une seule notification par validation, même si la fonction est appelée plusieurs fois
  const { data: logged } = await db.from("bingo_push_log")
    .upsert(fresh.map((x) => ({ player_id: player, cell: x.c, tick_at: x.at })), { ignoreDuplicates: true })
    .select("cell");
  const done = new Set((logged || []).map((r) => r.cell));
  const news = fresh.filter((x) => done.has(x.c)).map((x) => x.c);
  if (!news.length) return json({ sent: 0 });

  const { data: g } = await db.from("bingo_games").select("id,config").eq("id", p.bingo_id).maybeSingle();
  if (!g) return json({ sent: 0 });
  const cfg = g.config || {};
  const cellsCfg: { name?: string; pts?: number }[] = cfg.cells || [];

  // Destinataires : autres joueurs + hôte, sauf le compte de celui qui valide
  const { data: me } = await db.from("bingo_player_keys").select("user_id").eq("player_id", player).maybeSingle();
  const { data: others } = await db.from("bingo_players").select("id").eq("bingo_id", p.bingo_id).neq("id", player);
  const ids = (others || []).map((o) => o.id);
  const users = new Set<string>();
  if (ids.length) {
    const { data: ks } = await db.from("bingo_player_keys").select("user_id").in("player_id", ids);
    (ks || []).forEach((k) => k.user_id && users.add(k.user_id));
  }
  const { data: host } = await db.from("bingo_admin_keys").select("user_id").eq("bingo_id", p.bingo_id).maybeSingle();
  if (host?.user_id) users.add(host.user_id);
  if (me?.user_id) users.delete(me.user_id);
  const { data: muted } = await db.from("bingo_push_mutes").select("user_id").eq("bingo_id", p.bingo_id);
  (muted || []).forEach((m) => users.delete(m.user_id));
  if (!users.size) return json({ sent: 0 });
  const { data: subs } = await db.from("bingo_push_subs").select("endpoint,p256dh,auth").in("user_id", [...users]);
  if (!subs?.length) return json({ sent: 0 });

  const pts = news.reduce((s, c) => s + (Number(cellsCfg[c]?.pts) || 0), 0);
  const who = p.name || "Un joueur";
  const what = news.length === 1 ? `« ${cellsCfg[news[0]]?.name || "une case"} »` : `${news.length} cases`;
  const payload = {
    title: cfg.title || "Squadingo",
    body: `${who} a validé ${what}${pts ? ` · +${pts} pt${pts > 1 ? "s" : ""}` : ""}`,
    url: `${SITE}#b=${g.id}`,
    tag: `bingo-${g.id}`,
    bingo: g.id,
  };

  const vapidKeys = await webpush.importVapidKeys(JSON.parse(Deno.env.get("VAPID_KEYS")!));
  const server = await webpush.ApplicationServer.new({ contactInformation: CONTACT, vapidKeys });
  let sent = 0;
  await Promise.all(subs.map(async (s) => {
    try {
      await server.subscribe({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } })
        .pushTextMessage(JSON.stringify(payload), { ttl: 6 * 3600 });
      sent++;
    } catch (e) {
      const st = (e as { response?: Response }).response?.status;
      if (st === 404 || st === 410) await db.from("bingo_push_subs").delete().eq("endpoint", s.endpoint);
      else console.error("push", st || e);
    }
  }));
  return json({ sent });
});
