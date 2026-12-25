import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req) => {
  const respond = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
    status, headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return respond({ error: "Method not allowed" }, 405);

  const url = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anonKey || !serviceKey) return respond({ error: "Server secrets are not configured." }, 500);

  const authorization = req.headers.get("Authorization");
  if (!authorization) return respond({ error: "Admin login required." }, 401);
  const caller = createClient(url, anonKey, { global: { headers: { Authorization: authorization } } });
  const { data: { user }, error: authError } = await caller.auth.getUser();
  if (authError || !user) return respond({ error: "Valid Admin session required." }, 401);

  const service = createClient(url, serviceKey, { auth: { autoRefreshToken: false, persistSession: false } });
  const { data: admin, error: adminError } = await service.from("admin_users")
    .select("user_id").eq("user_id", user.id).maybeSingle();
  if (adminError || !admin) return respond({ error: "Admin access required." }, 403);

  let body: { worker_id?: string; password?: string };
  try { body = await req.json(); } catch { return respond({ error: "Invalid JSON." }, 400); }
  const { worker_id, password } = body;
  if (typeof worker_id !== "string" || typeof password !== "string" || password.length < 8 || password.length > 72) {
    return respond({ error: "Worker ID और 8 से 72 अक्षर का Password जरूरी है।" }, 400);
  }

  const { data: worker, error: workerError } = await service.from("workers")
    .select("id,name,phone,status,auth_user_id").eq("id", worker_id).maybeSingle();
  if (workerError || !worker) return respond({ error: "Worker नहीं मिला।" }, 404);
  if (worker.status !== "Approved") return respond({ error: "पहले Worker को Approve करें।" }, 409);
  if (worker.auth_user_id) return respond({ error: "इस Worker का Login पहले से लिंक है।" }, 409);

  const digits = String(worker.phone || "").replace(/\\D/g, "").slice(-10);
  if (digits.length !== 10) return respond({ error: "Worker का valid 10-digit मोबाइल नंबर नहीं है।" }, 400);
  const email = digits + "@worker.kaamsaathi.in";

  const { data: created, error: createError } = await service.auth.admin.createUser({
    email, password, email_confirm: true,
    user_metadata: { role: "worker", worker_id: worker.id },
  });
  if (createError || !created.user) return respond({ error: createError?.message || "Auth account नहीं बन पाया।" }, 400);

  const { data: linked, error: linkError } = await service.from("workers")
    .update({ auth_user_id: created.user.id }).eq("id", worker.id)
    .is("auth_user_id", null).eq("status", "Approved").select("id").maybeSingle();
  if (linkError || !linked) {
    await service.auth.admin.deleteUser(created.user.id);
    return respond({ error: "Worker account link नहीं हुआ; नया Auth account rollback किया गया।" }, 409);
  }
  return respond({ success: true, worker_id: worker.id });
});
