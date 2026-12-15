// JMAP : envoie un e-mail à l'équipe de modération à chaque nouveau signalement.
//
// Déclenchée par un "Database Webhook" Supabase sur INSERT dans public.reports
// (voir supabase/MODERATION.md pour la mise en place).
//
// Secrets à définir (Edge Functions > Secrets) :
//   RESEND_API_KEY   clé API Resend (https://resend.com)
//   ADMIN_EMAIL      adresse qui reçoit les alertes
//   WEBHOOK_SECRET   chaîne aléatoire, envoyée par le webhook dans l'en-tête x-webhook-secret
//   MAIL_FROM        (facultatif) expéditeur, par défaut "JMAP <onboarding@resend.dev>"
// SUPABASE_URL et SUPABASE_SERVICE_ROLE_KEY sont fournis automatiquement par Supabase.

import { createClient } from "npm:@supabase/supabase-js@2";

type Report = {
  id: number;
  reporter_id: string;
  reported_user_id: string | null;
  activity_id: string | null;
  reason: string;
  created_at: string;
};

const esc = (s: string) =>
  s.replace(/[&<>"']/g, (c) =>
    ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!
  );

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });

  const secret = Deno.env.get("WEBHOOK_SECRET");
  if (!secret || req.headers.get("x-webhook-secret") !== secret) {
    return new Response("Unauthorized", { status: 401 });
  }

  const payload = await req.json();
  if (payload?.type !== "INSERT" || payload?.table !== "reports") {
    return new Response("Ignored", { status: 200 });
  }
  const r = payload.record as Report;

  // Service role : lit les noms et titres sans être bloqué par les règles RLS.
  const db = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );
  const ids = [r.reporter_id, r.reported_user_id].filter((x): x is string => !!x);
  const [{ data: profiles }, { data: activity }, { count: previous }] = await Promise.all([
    db.from("profiles").select("id, display_name").in("id", ids),
    r.activity_id
      ? db.from("activities").select("title, city, starts_at").eq("id", r.activity_id).maybeSingle()
      : Promise.resolve({ data: null }),
    r.reported_user_id
      ? db.from("reports").select("id", { count: "exact", head: true })
        .eq("reported_user_id", r.reported_user_id)
      : Promise.resolve({ count: null }),
  ]);
  const name = (id: string | null) =>
    id ? `${profiles?.find((p) => p.id === id)?.display_name || "(sans prénom)"} · ${id}` : "—";

  const rows: [string, string][] = [
    ["Motif", r.reason],
    ["Signalé par", name(r.reporter_id)],
    ["Membre signalé", name(r.reported_user_id)],
    [
      "Activité",
      activity
        ? `${activity.title} (${activity.city}, ${activity.starts_at}) · ${r.activity_id}`
        : r.activity_id ?? "—",
    ],
    ["Signalements reçus pour ce membre", previous != null ? String(previous) : "—"],
    ["Date", r.created_at],
  ];
  const html = `
    <h2>Nouveau signalement JMAP #${r.id}</h2>
    <table cellpadding="6" style="border-collapse:collapse">
      ${rows.map(([k, v]) =>
        `<tr><td style="vertical-align:top"><b>${esc(k)}</b></td>` +
        `<td style="white-space:pre-wrap">${esc(v)}</td></tr>`
      ).join("")}
    </table>
    <p>À traiter sous 24 h : voir supabase/MODERATION.md.</p>`;

  const res = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${Deno.env.get("RESEND_API_KEY")}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      from: Deno.env.get("MAIL_FROM") ?? "JMAP <onboarding@resend.dev>",
      to: [Deno.env.get("ADMIN_EMAIL")],
      subject: `[JMAP] Signalement #${r.id}`,
      html,
    }),
  });
  if (!res.ok) {
    console.error("Resend a refusé l'e-mail", res.status, await res.text());
    return new Response("Email failed", { status: 502 });
  }
  return new Response("OK", { status: 200 });
});
