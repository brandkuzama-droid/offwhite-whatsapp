// دالة ow-webhook: تستقبل ردود العملاء وحالات التسليم من Meta
// الأسرار المطلوبة: OW_VERIFY_TOKEN , OW_APP_SECRET , OW_TOKEN , OW_PHONE_ID
// مهم: أوقف خيار Verify JWT لهذه الدالة، فالحماية هنا بتوقيع Meta
import { createClient } from "npm:@supabase/supabase-js@2";

// معرّفا رقم أوف وايت وحسابه في Meta (ليسا سريين)
const IDS: Record<string, string> = { OW_PHONE_ID: "1565258800002807", OW_WABA_ID: "1536103025086391" };
const env = (k: string) => Deno.env.get(k) ?? IDS[k] ?? "";
const secretKey = () => env("SUPABASE_SERVICE_ROLE_KEY") || JSON.parse(env("SUPABASE_SECRET_KEYS") || "{}").default;
const db = createClient(env("SUPABASE_URL"), secretKey(), { auth: { persistSession: false }, db: { schema: "offwhite" } });
const GRAPH = `${env("GRAPH_BASE") || "https://graph.facebook.com"}/${env("OW_API_VERSION") || "v24.0"}`;

async function rpc(fn: string, p: unknown) {
  const { data, error } = await db.rpc(fn, { p });
  if (error) throw new Error(`${fn}: ${error.message}`);
  return data;
}

async function validSignature(raw: Uint8Array, header: string) {
  const secret = env("OW_APP_SECRET");
  const hex = header.match(/^sha256=([0-9a-f]{64})$/)?.[1];
  if (!secret || !hex) return false;
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["verify"]);
  const sig = Uint8Array.from(hex.match(/../g)!, (h) => parseInt(h, 16));
  return crypto.subtle.verify("HMAC", key, sig, raw as BufferSource);
}

// ينزّل الملف من Meta (روابطها مؤقتة) ويحفظه في المخزن الخاص
const MAX_MEDIA = 20 * 1024 * 1024;
async function saveMedia(mid: number, media: { id: string; mime?: string }) {
  const auth = { Authorization: `Bearer ${env("OW_TOKEN")}` };
  const res = await fetch(`${GRAPH}/${media.id}`, { headers: auth, signal: AbortSignal.timeout(10000) });
  const info = await res.json().catch(() => ({}));
  if (!res.ok || !info.url) return null;
  if (Number(info.file_size) > MAX_MEDIA) return null;
  const file = await fetch(info.url, { headers: auth, signal: AbortSignal.timeout(40000) });
  if (!file.ok) return null;
  const bytes = new Uint8Array(await file.arrayBuffer());
  if (!bytes.length || bytes.length > MAX_MEDIA) return null;
  const path = `${mid}`;
  const { error } = await db.storage.from("offwhite-media").upload(path, bytes, { contentType: "application/octet-stream", upsert: true });
  if (error) console.error("storage", error.message); else await rpc("svc_media_saved", { mid, path });
  return bytes;
}
const later = (p: Promise<unknown>) => {
  const q = p.catch((e) => console.error("media", e)), rt = (globalThis as any).EdgeRuntime;
  if (rt?.waitUntil) rt.waitUntil(q);
};

const LABELS: Record<string, string> = {
  image: "📷 صورة", video: "🎬 فيديو", audio: "🎤 رسالة صوتية", document: "📄 ملف", sticker: "ملصق", location: "📍 موقع", contacts: "👤 جهة اتصال",
};
function textOf(m: any): string {
  if (m.type === "text") return m.text?.body ?? "";
  if (m.type === "button") return m.button?.text ?? "";
  if (m.type === "interactive") return m.interactive?.button_reply?.title ?? m.interactive?.list_reply?.title ?? "رد تفاعلي";
  if (m.type === "location" && Number.isFinite(m.location?.latitude) && Number.isFinite(m.location?.longitude)) {
    return `📍 ${m.location.name || "موقع"}\nhttps://maps.google.com/?q=${m.location.latitude},${m.location.longitude}`;
  }
  const caption = m[m.type]?.caption;
  return (LABELS[m.type] ?? "رسالة غير مدعومة") + (caption ? `: ${caption}` : "");
}

function mediaOf(m: any) {
  const x = m[m.type];
  if (!["image", "video", "audio", "document", "sticker"].includes(m.type) || !/^\d+$/.test(x?.id ?? "")) return null;
  return { type: m.type, id: x.id, mime: String(x.mime_type ?? "").split(";")[0], name: x.filename?.slice(0, 120), caption: x.caption?.slice(0, 1000) };
}

async function confirm(m: any, uid: number, text: string) {
  try {
    const res = await fetch(`${GRAPH}/${env("OW_PHONE_ID")}/messages`, {
      method: "POST",
      headers: { Authorization: `Bearer ${env("OW_TOKEN")}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        messaging_product: "whatsapp", ...(m.from ? { to: m.from } : { recipient: m.from_user_id }), type: "text", text: { body: text },
      }),
      signal: AbortSignal.timeout(10000),
    });
    const wamid = (await res.json())?.messages?.[0]?.id;
    if (wamid) await rpc("svc_log_reply", { id: uid, body: text, wamid });
  } catch (e) { console.error("confirm", e); }
}

Deno.serve(async (req) => {
  const url = new URL(req.url);
  if (req.method === "GET") {
    const ok = env("OW_VERIFY_TOKEN") && url.searchParams.get("hub.verify_token") === env("OW_VERIFY_TOKEN");
    return ok ? new Response(url.searchParams.get("hub.challenge") ?? "") : new Response("forbidden", { status: 403 });
  }
  if (req.method !== "POST") return new Response("method", { status: 405 });
  const raw = new Uint8Array(await req.arrayBuffer());
  if (!await validSignature(raw, req.headers.get("x-hub-signature-256") ?? "")) return new Response("bad signature", { status: 401 });

  try {
    const payload = JSON.parse(new TextDecoder().decode(raw));
    for (const entry of payload.entry ?? []) {
      for (const { value: v } of entry.changes ?? []) {
        // رقم آخر: نتجاهله. (رقم أوف وايت قد يظهر تحت أكثر من حساب واتساب، فالمرجع معرّف الرقم)
        if (v?.metadata?.phone_number_id !== env("OW_PHONE_ID")) continue;
        for (const s of v.statuses ?? []) {
          const e = s.errors?.[0];
          await rpc("svc_status", {
            wamid: s.id, status: s.status, bsuid: s.recipient_user_id ?? v.contacts?.[0]?.user_id,
            error: e ? `${e.code}: ${e.error_data?.details || e.title}` : null,
          });
        }
        for (const m of v.messages ?? []) {
          if (["reaction", "system", "unsupported"].includes(m.type) || (!m.from && !m.from_user_id)) continue;
          const who = v.contacts?.find((c: any) => (m.from && c.wa_id === m.from) || (m.from_user_id && c.user_id === m.from_user_id));
          const media = mediaOf(m);
          const r = await rpc("svc_inbound", {
            phone: m.from, bsuid: m.from_user_id ?? who?.user_id, name: who?.profile?.name, wamid: m.id, ts: m.timestamp, body: textOf(m), media,
          });
          if (media && r?.mid) later(saveMedia(r.mid, media));
          if (r?.action === "optout") await confirm(m, r.contact_id, "تم إيقاف الرسائل الإعلانية من أوف وايت. للعودة أرسل: اشتراك");
          if (r?.action === "optin") await confirm(m, r.contact_id, "أهلًا بك من جديد، تم تفعيل عروض أوف وايت. للإيقاف أرسل: إيقاف");
        }
        for (const x of v.user_preferences ?? []) {
          if (x.category === "marketing_messages" && (x.wa_id || x.user_id)) {
            await rpc("svc_preference", { phone: x.wa_id, bsuid: x.user_id, value: x.value });
          }
        }
      }
    }
    return new Response("ok");
  } catch (e) {
    console.error(e);
    return new Response("retry", { status: 500 }); // Meta تعيد المحاولة، والتكرار آمن
  }
});
