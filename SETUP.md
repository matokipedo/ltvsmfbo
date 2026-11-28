# Setup (free tools only)

Think of it as building the village gate before opening day: the database is the gatehouse, the keys are the gate keys, the hosting is the road in.

1. **Supabase project.** In the matokipedo Supabase org: New project "LTVSM" (free plan). SQL Editor → paste the *contents* of `supabase/schema.sql` → Run. "Success. No rows returned" means done.
2. **Keys.** Project Settings → API: copy the Project URL and the publishable key into `config.js` here and in the public repo `ltvsmf`. Never the service_role key.
3. **Host.** Public site: GitHub Pages on `matokipedo/ltvsmf` (branch `main`, root). Back office: Cloudflare Pages project `ltvsmfbo` (the ship script uploads it).
4. **Auth URLs.** Supabase → Authentication → URL Configuration: Site URL `https://ltvsmfbo.pages.dev`, Redirect URLs `https://ltvsmfbo.pages.dev/**` and `http://localhost:8080/**` (check for stray characters).
5. **First owner.** Open the back office, Create account with email + password, confirm the email, sign in, open "First-time setup" and press **Claim owner**. Then switch public sign-ups OFF (Authentication → Sign In / Providers).
6. **Team.** Settings → Team: people press Create account first, then the owner adds their email as viewer, editor or owner. (Sign-ups must be on briefly while they create accounts, or create them in Authentication → Users.)
7. **Sound-check.** Send one message from the public contact form, see it under Enquiries and Pipeline health, then hide it.
