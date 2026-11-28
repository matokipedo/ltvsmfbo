# Changelog

## 1.0.1 (2026-11-28)
- Matokipedo branding footer ("Live infrastructure monitoring by Matokipedo" with the avatar) under the version footer on every screen, from the shared `mk-brand.js` snippet; it takes the footer's own colour in every theme.

## 1.0.0 (2026-11-28)
- First Let Them Village back office, built from the house back-office template (MDFBO 1.4.0 / Triber layout): sticky header, underlined tabs, Auto / Light / Dark + Warm, View public site, version footer on every screen (sign-in, new password, no access, not connected).
- Overview: period picker (7 days to all time), key-number tiles with change vs the previous period and daily sparkbars (click opens Trends), funding tiles (budget, secured, funders in play), highlights, top places with a Zimbabwe map, pipeline health, CSV export.
- Trends: measure × split (area, country, city, language, enquiry type) × period, line chart with hover, this vs previous table, click a row to zoom in.
- Places: the same drill-down from countries to cities, with circles on a simplified Zimbabwe map and diamonds for the village and the rock-art caves.
- Funders: the 25 merged funders as a pipeline (Research → Contacted → Applying → Submitted → Awarded / Declined / Parked), capital-stack bars per arm against the plan's targets, asks, awards, next steps and dates, flags, CSV.
- Enquiries: moderation of the public form (new / replied / closed / hidden), team notes, email reply link, count badge on the tab.
- Settings: Team (owner adds people by email), sign-in methods with passkeys, change password, appearance help, safety checklist.
- Standard sign-in: Google, Apple, Microsoft, Yahoo, passkey, email + password, forgot password, claim first owner.
- Preview with sample data (`?demo`) while config.js is empty: made-up visits and enquiries marked “sample”, the real funder list, nothing saved.
- Database: `supabase/schema.sql` (all objects prefixed `ltv_`), RLS on every table, public writes only through `ltv_track` / `ltv_enquire`, 25 funders seeded. 29 checks pass in `supabase/tests/run_tests.mjs`.
