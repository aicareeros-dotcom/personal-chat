import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
});

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return reply({ error: 'Method not allowed' }, 405);
  try {
    const url = Deno.env.get('SUPABASE_URL')!;
    const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
    const anonKey = Deno.env.get('SUPABASE_ANON_KEY') || req.headers.get('apikey') || ''; 
    if (!url || !serviceKey || !anonKey) return reply({ error: 'Function secrets are not configured.' }, 500);
    const { username, password } = await req.json();
    const clean = String(username || '').replace(/^@/, '').trim().toLowerCase();
    if (!/^[a-z0-9_]{3,20}$/.test(clean) || typeof password !== 'string' || !password) {
      return reply({ error: 'Enter a valid username and password.' }, 400);
    }
    const admin = createClient(url, serviceKey, { auth: { persistSession: false } });
    const publicClient = createClient(url, anonKey, { auth: { persistSession: false } });
    const { data: profile, error: profileError } = await admin.from('profiles').select('id').eq('username', clean).maybeSingle();
    if (profileError || !profile) return reply({ error: 'Invalid username or password.' }, 401);
    const { data: userData, error: userError } = await admin.auth.admin.getUserById(profile.id);
    const email = userData?.user?.email;
    if (userError || !email) return reply({ error: 'Invalid username or password.' }, 401);
    const { data, error } = await publicClient.auth.signInWithPassword({ email, password });
    if (error || !data.session) return reply({ error: 'Invalid username or password.' }, 401);
    return reply({ access_token: data.session.access_token, refresh_token: data.session.refresh_token });
  } catch (_error) {
    return reply({ error: 'Login could not be completed. Please try again.' }, 500);
  }
});
