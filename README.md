# MAEL FOODS Enterprise Management System

The MAEL FOODS EMS is the internal operating platform for the company's principal-trader model: supplier procurement, inventory ownership and control, customer sales, fulfilment, finance, governance and reporting.

## Technology foundation

- React + TypeScript + Vite application
- Supabase Auth and PostgreSQL
- Row-level security and server-side business controls
- Vercel hosting
- GitHub source control and versioned SQL migrations

## Local development

Requirements: Node.js 22 or later.

1. Install locked dependencies:

   ```bash
   npm ci
   ```

2. Create `.env.local` with the browser-safe Supabase settings:

   ```dotenv
   VITE_SUPABASE_URL=https://YOUR_PROJECT_REF.supabase.co
   VITE_SUPABASE_PUBLISHABLE_KEY=sb_publishable_...
   ```

3. Start the development server:

   ```bash
   npm run dev
   ```

4. Run the production build and TypeScript checks:

   ```bash
   npm run build
   npm run lint
   ```

## Security requirements

- Never put Supabase secret/service-role keys, database passwords or AI provider keys in browser code or any `VITE_*` variable.
- Browser access uses only the Supabase publishable key; PostgreSQL grants, RLS and authorised server-side functions enforce access.
- Internal accounts are provisioned by authorised administrators. Public self-registration is not enabled in the EMS.
- Business roles and approval authority must be assigned through controlled, auditable server-side workflows. Do not trust browser-supplied role claims or editable user metadata.
- Do not use fabricated sample transactions as live company data.
- AI features remain disabled until an authenticated server-side integration is implemented.

## Implementation status

The application shell and Supabase sign-in flow are under active development. Database modules exist in the Supabase project, but not every workflow has been connected to production application screens or end-to-end tested. Deployment and database status must be verified before describing any capability as production-ready.

## Source layout

- `src/App.tsx` — authenticated EMS workspace
- `src/lib/supabase.ts` — browser-safe Supabase client
- `src/services/` — application service boundaries
- `supabase/migrations/` — versioned database changes
- `server.ts` — local Express/Vite development server and health endpoint
