import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const allowedOrigins = new Set([
  "https://ems.maelfoods.com",
  "http://localhost:5173",
]);

function corsHeaders(origin: string | null) {
  const headers: Record<string, string> = {
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
  if (origin && allowedOrigins.has(origin)) headers["Access-Control-Allow-Origin"] = origin;
  return headers;
}

Deno.serve(async (req: Request) => {
  const headers = corsHeaders(req.headers.get("Origin"));
  if (req.method === "OPTIONS") return new Response("ok", { status: 204, headers });
  if (req.headers.get("Origin") && !allowedOrigins.has(req.headers.get("Origin")!)) {
    return new Response(JSON.stringify({ error: "Origin not allowed" }), { status: 403, headers: { ...headers, "Content-Type": "application/json" } });
  }
  if (req.method !== "POST") return new Response(JSON.stringify({ error: "Method not allowed" }), { status: 405, headers: { ...headers, "Content-Type": "application/json" } });
  try {
    const url = Deno.env.get("SUPABASE_URL");
    const anon = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !anon || !service) throw new Error("Server authentication configuration is incomplete.");
    const authorization = req.headers.get("Authorization");
    if (!authorization?.startsWith("Bearer ")) return new Response(JSON.stringify({ error: "Authentication required" }), { status: 401, headers: { ...headers, "Content-Type": "application/json" } });
    const token = authorization.slice(7);
    const caller = createClient(url, anon, { global: { headers: { Authorization: authorization } }, auth: { persistSession: false, autoRefreshToken: false } });
    const { data: authData, error: authError } = await caller.auth.getUser(token);
    if (authError || !authData.user) return new Response(JSON.stringify({ error: "Invalid session" }), { status: 401, headers: { ...headers, "Content-Type": "application/json" } });
    const { data: perms, error: permError } = await caller.rpc("current_user_permissions", { p_organisation_id: null });
    const permissionCodes = Array.isArray(perms) ? perms.map((p: { permission_code: string }) => p.permission_code) : [];
    if (permError || !permissionCodes.includes("identity.users.invite") || !permissionCodes.includes("hr.employees.create")) {
      return new Response(JSON.stringify({ error: "You are not authorised to invite and create employee records." }), { status: 403, headers: { ...headers, "Content-Type": "application/json" } });
    }
    const body = await req.json();
    const email = String(body.email ?? "").trim().toLowerCase();
    const displayName = String(body.display_name ?? "").trim();
    const phoneNumber = String(body.phone_number ?? "").trim();
    if (email.length > 254 || displayName.length > 120 || phoneNumber.length > 40 ||
        !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || displayName.length < 2) {
      return new Response(JSON.stringify({ error: "A valid work email and employee name are required." }), { status: 400, headers: { ...headers, "Content-Type": "application/json" } });
    }
    const admin = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });
    const { data, error } = await admin.auth.admin.inviteUserByEmail(email, {
      data: { display_name: displayName },
      // Invitation links must return to the EMS activation screen, never the public website.
      redirectTo: "https://ems.maelfoods.com/",
    });
    if (error) throw error;
    if (!data.user) throw new Error("Invitation did not return a user record.");
    const { error: profileError } = await admin.rpc("provision_invited_profile", {
      p_user_id: data.user.id,
      p_display_name: displayName,
      p_phone_number: phoneNumber || null,
    });
    if (profileError) throw profileError;
    return new Response(JSON.stringify({ user_id: data.user.id, email: data.user.email, invitation_sent: true }), { status: 200, headers: { ...headers, "Content-Type": "application/json" } });
  } catch (error) {
    const message = error instanceof Error ? error.message : "Invitation failed.";
    return new Response(JSON.stringify({ error: message }), { status: 400, headers: { ...headers, "Content-Type": "application/json" } });
  }
});