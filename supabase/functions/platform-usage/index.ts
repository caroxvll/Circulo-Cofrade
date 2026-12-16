import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

async function isAdmin(req: Request, url: string, anon: string, service: string) {
  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!token) return false;
  const userClient = createClient(url, anon, {
    global: { headers: { Authorization: `Bearer ${token}` } },
  });
  const { data: { user } } = await userClient.auth.getUser();
  if (!user) return false;
  const admin = createClient(url, service);
  const { data: profile } = await admin
    .from("profiles")
    .select("role, suspended_at")
    .eq("id", user.id)
    .maybeSingle();
  return profile?.role === "admin" && profile.suspended_at == null;
}

function rows(payload: unknown): Record<string, unknown>[] {
  if (Array.isArray(payload)) return payload as Record<string, unknown>[];
  if (payload && typeof payload === "object") {
    const object = payload as Record<string, unknown>;
    if (Array.isArray(object.result)) return object.result as Record<string, unknown>[];
    if (Array.isArray(object.data)) return object.data as Record<string, unknown>[];
  }
  return [];
}

function limitFromEnv(name: string, fallback: number) {
  const value = Number(Deno.env.get(name));
  return Number.isFinite(value) && value > 0 ? value : fallback;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  // supabase-js y supabase_flutter invocan Edge Functions con POST.
  if (req.method !== "GET" && req.method !== "POST") {
    return json({ error: "Método no permitido" }, 405);
  }

  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const managementToken = Deno.env.get("COFRADEO_MANAGEMENT_API_TOKEN");
  const projectRef = Deno.env.get("COFRADEO_PROJECT_REF");
  if (!url || !anon || !service) return json({ error: "Faltan secretos base de Supabase" }, 500);
  if (!(await isAdmin(req, url, anon, service))) return json({ error: "Solo administradores" }, 403);
  if (!managementToken || !projectRef) {
    return json({ configured: false, message: "Falta configurar el acceso de solo lectura a métricas." });
  }

  // Solo SELECT: el token requerido puede limitarse a database_read.
  const metricsQuery = `select pg_database_size(current_database())::bigint as database_bytes,
    coalesce(sum(coalesce((metadata->>'size')::bigint, 0)), 0)::bigint as storage_bytes,
    count(*)::bigint as file_count from storage.objects`;
  const bucketsQuery = `select bucket_id as bucket,
    coalesce(sum(coalesce((metadata->>'size')::bigint, 0)), 0)::bigint as bytes,
    count(*)::bigint as files from storage.objects group by bucket_id order by bytes desc`;
  const endpoint = `https://api.supabase.com/v1/projects/${projectRef}/database/query`;
  const headers = { Authorization: `Bearer ${managementToken}`, "Content-Type": "application/json" };
  const [metricsResponse, bucketsResponse] = await Promise.all([
    fetch(endpoint, { method: "POST", headers, body: JSON.stringify({ query: metricsQuery, read_only: true }) }),
    fetch(endpoint, { method: "POST", headers, body: JSON.stringify({ query: bucketsQuery, read_only: true }) }),
  ]);
  if (!metricsResponse.ok || !bucketsResponse.ok) {
    const failed = metricsResponse.ok ? bucketsResponse : metricsResponse;
    const detail = (await failed.text().catch(() => "")).slice(0, 300);
    const hint = failed.status === 401 || failed.status === 403
      ? "El token de gestión no es válido o no tiene permiso database_read sobre este proyecto."
      : failed.status === 404
      ? "COFRADEO_PROJECT_REF no coincide con ningún proyecto accesible con ese token."
      : "La Management API de Supabase rechazó la consulta.";
    return json({
      configured: false,
      message: `${hint} (HTTP ${failed.status}${detail ? `: ${detail}` : ""})`,
    }, 502);
  }
  const metricRows = rows(await metricsResponse.json());
  const bucketRows = rows(await bucketsResponse.json());
  const metric = metricRows[0] ?? {};
  return json({
    configured: true,
    refreshedAt: new Date().toISOString(),
    databaseBytes: Number(metric.database_bytes ?? 0),
    storageBytes: Number(metric.storage_bytes ?? 0),
    fileCount: Number(metric.file_count ?? 0),
    buckets: bucketRows.map((row) => ({ bucket: String(row.bucket ?? "sin-bucket"), bytes: Number(row.bytes ?? 0), files: Number(row.files ?? 0) })),
    limits: {
      databaseBytes: limitFromEnv("DATABASE_LIMIT_BYTES", 500 * 1024 * 1024),
      storageBytes: limitFromEnv("STORAGE_LIMIT_BYTES", 1024 * 1024 * 1024),
    },
  });
});
