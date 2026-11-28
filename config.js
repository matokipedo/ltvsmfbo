// Let Them Village back office - connection settings (same Supabase project as the public site).
// Use the *publishable / anon* key only. NEVER put the service_role / secret key here.
// Access is enforced by Row Level Security: only people in ltv_admin_roles can see or change anything.
// Leave supabaseUrl empty to show "Not connected yet" with a sample-data preview (?demo). Project: LTVSM (matokipedo org).
window.LTVBO_CONFIG = {
  supabaseUrl: "https://gblsmggzvpkrebvpjlzj.supabase.co",
  supabaseKey: "sb_publishable_IBY1vRy9HyLzfHalWcxzTw_80-4vzBr",
  passkeys: true,                                         // set false to hide passkey buttons
  publicSiteUrl: "https://matokipedo.github.io/ltvsmf/site/"   // "View public site" button (the funder page is at /ltvsmf/)
};
