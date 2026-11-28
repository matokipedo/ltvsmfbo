# Let Them Village back office (private)

Team-only back office for Let Them Cultural Village, Domboshava. Static `index.html` + `config.js`, hosted free on Cloudflare Pages (`ltvsmfbo.pages.dev`). Public site: `matokipedo/ltvsmf`.

- Setup steps: `SETUP.md`. Sign-in providers and costs: `SIGNIN.md`.
- Database: paste the contents of `supabase/schema.sql` into the Supabase SQL editor and Run (safe to run again; it keeps pipeline work).
- Edit funders in `supabase/seed/funders.json`, then `python3 supabase/build_schema.py`.
- Tests: `npm i @electric-sql/pglite && node supabase/tests/run_tests.mjs`.
- Preview without a database: open `index.html?demo` from a local server (`python3 -m http.server 8080`).
