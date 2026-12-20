// Consumo · «Liberar espacio» (solo admin).
// Acciones:
//   orphans_scan      → archivos de Storage que nadie usa
//   orphans_delete    → borra los elegidos (vuelve a comprobar que siguen huérfanos)
//   content_candidates→ eventos / noticias / Para ti antiguos, temas sin actividad
//   content_apply     → quitar imágenes · borrar · cerrar temas, y libera
//                       de Storage las imágenes que hayan quedado sin uso
// Requiere supabase/storage_cleanup.sql.
import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

type Kind = "events" | "news" | "para_ti" | "topics";
type Mode = "strip" | "delete" | "close";

type Body = {
  action?: string;
  minAgeDays?: number;
  items?: Array<{ bucket?: string; name?: string }>;
  kind?: Kind;
  months?: number;
  mode?: Mode;
  ids?: string[];
};

type OrphanRow = {
  bucket_id: string;
  name: string;
  bytes: number;
  created_at: string;
};

const KINDS: Kind[] = ["events", "news", "para_ti", "topics"];
const MODES: Mode[] = ["strip", "delete", "close"];
const STORAGE_URL_RE =
  /\/storage\/v1\/object\/(?:public|sign|authenticated)\/([^/\s"'?#]+)\/([^\s"'?#)<>\]\\]+)/;

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

async function assertAdmin(
  req: Request,
  supabaseUrl: string,
  anonKey: string,
  serviceRoleKey: string,
): Promise<{ ok: true } | { ok: false; status: number; error: string }> {
  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "").trim();
  if (!token) return { ok: false, status: 401, error: "No autenticado" };

  const userClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: `Bearer ${token}` } },
  });
  const { data: { user }, error } = await userClient.auth.getUser();
  if (error || !user) return { ok: false, status: 401, error: "Sesión inválida" };

  const admin = createClient(supabaseUrl, serviceRoleKey);
  const { data: profile } = await admin
    .from("profiles")
    .select("role, suspended_at")
    .eq("id", user.id)
    .maybeSingle();
  if (!profile || profile.role !== "admin" || profile.suspended_at != null) {
    return { ok: false, status: 403, error: "Solo un admin puede liberar espacio" };
  }
  return { ok: true };
}

function sqlMissing(message: string): boolean {
  return /admin_storage_orphans|admin_cleanup_|storage_cleanup_|does not exist|schema cache/i
    .test(message);
}

async function scanOrphans(admin: SupabaseClient, minAgeDays: number): Promise<OrphanRow[]> {
  const { data, error } = await admin.rpc("admin_storage_orphans", {
    p_min_age_days: minAgeDays,
  });
  if (error) throw new Error(error.message);
  return (data ?? []) as OrphanRow[];
}

/** Borra de Storage, agrupando por bucket y en tandas de 100. */
async function removeObjects(
  admin: SupabaseClient,
  rows: OrphanRow[],
): Promise<{ deleted: number; bytes: number; errors: string[] }> {
  const byBucket = new Map<string, OrphanRow[]>();
  for (const row of rows) {
    const list = byBucket.get(row.bucket_id) ?? [];
    list.push(row);
    byBucket.set(row.bucket_id, list);
  }
  let deleted = 0;
  let bytes = 0;
  const errors: string[] = [];
  for (const [bucket, list] of byBucket) {
    for (let i = 0; i < list.length; i += 100) {
      const chunk = list.slice(i, i + 100);
      const { data, error } = await admin.storage.from(bucket).remove(chunk.map((r) => r.name));
      if (error) {
        errors.push(`${bucket}: ${error.message}`);
        continue;
      }
      const removed = new Set((data ?? []).map((o: { name: string }) => o.name));
      for (const row of chunk) {
        if (removed.has(row.name)) {
          deleted += 1;
          bytes += Number(row.bytes) || 0;
        }
      }
    }
  }
  return { deleted, bytes, errors };
}

function keyOf(bucket: string, name: string): string {
  return `${bucket}\u0000${name}`;
}

function parseStorageUrl(url: string): { bucket: string; name: string } | null {
  const match = url.match(STORAGE_URL_RE);
  if (!match) return null;
  let name = match[2];
  try {
    name = decodeURIComponent(name);
  } catch {
    // ruta sin codificar
  }
  return { bucket: match[1], name };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return jsonResponse({ error: "Método no permitido" }, 405);

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!supabaseUrl || !anonKey || !serviceRoleKey) {
      return jsonResponse({ error: "Faltan variables de entorno Supabase" }, 500);
    }

    const auth = await assertAdmin(req, supabaseUrl, anonKey, serviceRoleKey);
    if (!auth.ok) return jsonResponse({ error: auth.error }, auth.status);

    let body: Body = {};
    try {
      body = await req.json();
    } catch {
      body = {};
    }
    const admin = createClient(supabaseUrl, serviceRoleKey);
    const minAgeDays = Math.max(1, Math.min(365, Math.round(Number(body.minAgeDays) || 7)));

    switch (body.action) {
      case "orphans_scan": {
        const rows = await scanOrphans(admin, minAgeDays);
        return jsonResponse({
          ok: true,
          minAgeDays,
          count: rows.length,
          bytes: rows.reduce((sum, r) => sum + (Number(r.bytes) || 0), 0),
          items: rows.map((r) => ({
            bucket: r.bucket_id,
            name: r.name,
            bytes: Number(r.bytes) || 0,
            createdAt: r.created_at,
            url: admin.storage.from(r.bucket_id).getPublicUrl(r.name).data.publicUrl,
          })),
        });
      }

      case "orphans_delete": {
        const wanted = new Set(
          (body.items ?? [])
            .filter((i) => i.bucket && i.name)
            .map((i) => keyOf(i.bucket!, i.name!)),
        );
        if (!wanted.size) return jsonResponse({ ok: true, deleted: 0, bytes: 0 });
        // Nunca nos fiamos de la lista del navegador: se vuelve a escanear.
        const still = (await scanOrphans(admin, minAgeDays)).filter((r) =>
          wanted.has(keyOf(r.bucket_id, r.name))
        );
        const result = await removeObjects(admin, still);
        return jsonResponse({
          ok: true,
          ...result,
          skipped: wanted.size - still.length,
        });
      }

      case "content_candidates": {
        if (!body.kind || !KINDS.includes(body.kind)) {
          return jsonResponse({ error: "Tipo no válido" }, 400);
        }
        const months = Math.max(1, Math.min(120, Math.round(Number(body.months) || 12)));
        const { data, error } = await admin.rpc("admin_cleanup_candidates", {
          p_kind: body.kind,
          p_months: months,
        });
        if (error) throw new Error(error.message);
        return jsonResponse({ ok: true, kind: body.kind, months, items: data ?? [] });
      }

      case "content_apply": {
        if (!body.kind || !KINDS.includes(body.kind)) {
          return jsonResponse({ error: "Tipo no válido" }, 400);
        }
        if (!body.mode || !MODES.includes(body.mode)) {
          return jsonResponse({ error: "Acción no válida" }, 400);
        }
        const ids = (body.ids ?? []).map(String).filter(Boolean).slice(0, 500);
        if (!ids.length) return jsonResponse({ ok: true, affected: 0, deleted: 0, bytes: 0 });

        const { data, error } = await admin.rpc("admin_cleanup_apply", {
          p_kind: body.kind,
          p_mode: body.mode,
          p_ids: ids,
        });
        if (error) throw new Error(error.message);
        const row = (Array.isArray(data) ? data[0] : data) as
          | { affected: number; released_urls: string[] | null }
          | null;
        const affected = Number(row?.affected) || 0;

        // Imágenes que esas filas dejaron de usar: se borran solo si ya no
        // las usa nadie más (una portada puede estar repetida en otro sitio).
        const released = new Set<string>();
        for (const url of row?.released_urls ?? []) {
          const parsed = parseStorageUrl(url);
          if (parsed) released.add(keyOf(parsed.bucket, parsed.name));
        }
        let storage = { deleted: 0, bytes: 0, errors: [] as string[] };
        if (released.size) {
          const orphans = (await scanOrphans(admin, 1)).filter((r) =>
            released.has(keyOf(r.bucket_id, r.name))
          );
          storage = await removeObjects(admin, orphans);
        }
        return jsonResponse({ ok: true, affected, ...storage });
      }

      default:
        return jsonResponse({ error: "Acción desconocida" }, 400);
    }
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    console.error("storage-cleanup", message);
    if (sqlMissing(message)) {
      return jsonResponse({ error: "Falta ejecutar supabase/storage_cleanup.sql en Supabase." }, 500);
    }
    return jsonResponse({ error: message }, 500);
  }
});
