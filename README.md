# BizAssist

> **One Platform, Every Business.**

BizAssist is a business management platform for owners who operate one or more businesses. Its goal is to give different industries a familiar, relevant experience through one application and one shared Supabase PostgreSQL database, while keeping each business's records isolated.

The current project includes account authentication and recovery, business onboarding and switching, configurable business settings, industry-aware dashboards and navigation, and a working product and inventory foundation. It is an active project: the presence of a module in the industry catalog or disabled sidebar does not mean that operational workflow is complete.

[![Next.js](https://img.shields.io/badge/Next.js-15-black?logo=next.js)](https://nextjs.org/)
[![React](https://img.shields.io/badge/React-19-149eca?logo=react)](https://react.dev/)
[![TypeScript](https://img.shields.io/badge/TypeScript-5.7-3178c6?logo=typescript)](https://www.typescriptlang.org/)
[![Supabase](https://img.shields.io/badge/Supabase-Auth%20%2B%20Postgres-3ecf8e?logo=supabase)](https://supabase.com/)
[![Tailwind CSS](https://img.shields.io/badge/Tailwind%20CSS-3.4-06b6d4?logo=tailwindcss)](https://tailwindcss.com/)

## Table of contents

- [Project status](#project-status)
- [Supported business types](#supported-business-types)
- [What works today](#what-works-today)
- [How BizAssist works](#how-bizassist-works)
- [Technology](#technology)
- [Project structure](#project-structure)
- [Getting started](#getting-started)
- [Authentication setup](#authentication-setup)
- [Database architecture](#database-architecture)
- [Security](#security)
- [Development commands](#development-commands)
- [Roadmap](#roadmap)
- [Contributing](#contributing)
- [License](#license)

## Project status

BizAssist is an evolving product foundation, not a complete or production-certified ERP. The table below distinguishes the current implementation from industry configuration and future workflows.

| Status | Area | Current state |
| --- | --- | --- |
| **Implemented** | Accounts | Email/password sign-up and sign-in, email verification callback, email recovery link, password reset, and server-side recovery session checks. |
| **Implemented** | Business setup | Guided onboarding, nine business categories, primary/additional categories, business profile and operating preferences. |
| **Implemented** | Multi-business | Users can have membership in multiple business profiles, switch the active workspace, and maintain separate profile settings and business-scoped data. |
| **Implemented** | Product and inventory foundation | Product create, edit, detail, search, filters, sorting, pagination, list/card views, opening stock, stock adjustments, stock history, and pharmacy batch/expiry records. |
| **Implemented** | Access foundation | Business membership and role checks in server operations; RLS and database functions for business-level data access. |
| **Partial** | Industry-specific experience | All nine industries influence navigation, dashboard/product labels, and product attributes. Their full operational workflows are not all implemented. |
| **Partial** | Dashboard | Reads real product and stock information. Sales, revenue, profit, orders, and accounting analytics are not available because the underlying workflows are not implemented. |
| **Planned** | Remaining ERP workflows | Sales/POS, purchases, customer and supplier records, payments, accounting, expenses, invoices, reports, and employee workflows. |
| **Planned** | Advanced industry workflows | Variants, serial/IMEI tracking, repairs, prescriptions/compliance, restaurant ordering, e-commerce fulfillment, and distribution operations. |

## Supported business types

The onboarding catalog accepts all nine categories. “Configured” means the category can be selected and drives the shared interface; it does not claim that every industry module is operational.

| Business type | Current industry-specific support |
| --- | --- |
| Grocery store | Category configuration and product attributes such as expiry date and aisle/shelf. |
| Clothing store | Category configuration and product attributes such as size, color, fabric, and collection. Full size/color variant management is planned. |
| Electronics store | Category configuration and product attributes such as model, serial/IMEI, and warranty duration. Device-level tracking and repair workflows are planned. |
| Pharmacy / medicine shop | Generic medicine details and batch/expiry records. Prescription and regulatory workflows are not implemented. |
| Restaurant | Menu-style product fields such as description, preparation time, and ingredients. Orders, tables, and kitchen workflows are planned. |
| Wholesale business | Wholesale product terminology and attributes such as minimum order quantity and pack size. Price tiers, orders, and credit workflows are planned. |
| Hardware store | Product attributes for dimensions and material/specification. Measurement-focused stock workflows are planned. |
| E-commerce business | Catalog fields for sales channel and fulfillment SKU. Online orders, shipping, returns, and integrations are planned. |
| Distributor | Catalog fields for dealer SKU and territory. Dealer, representative, transfer, and route workflows are planned. |

## What works today

### Authentication and account recovery

- Sign up with full name, Indian mobile contact, email, and password, with server-side validation.
- Sign in with Supabase Auth.
- Verify email through the `/auth/callback` route.
- Request an email password recovery link.
- Optionally recover by phone using Supabase Phone Auth and a configured SMS provider. Phone recovery uses a six-digit Supabase OTP; it is not simulated.
- Update a password only after the callback establishes a valid authenticated recovery session.

### Onboarding and business workspaces

After email verification, a user without an existing workspace is sent to onboarding. The flow collects a primary business category, optional additional categories, business and owner details, and preferences such as currency, financial year, inventory, billing, and payment preference.

Business creation is submitted through a server action to a PostgreSQL function. The function creates the business, owner membership, category selections, and starting module configuration together. A user can create or join multiple profiles and switch between memberships from the workspace header.

### Industry-aware dashboard and navigation

The primary business type controls shared dashboard labels, product terminology, product-specific fields, and navigation order. Module visibility also depends on the business's enabled modules. Implemented routes link to real pages; planned modules are shown disabled as “Soon”.

Dashboard statistics come from database queries scoped to the current business. Empty or unimplemented sales metrics are not filled with demo values.

### Products and inventory

The product catalog supports:

- Product name, SKU, barcode, category, brand, unit, prices, low-stock threshold, and industry-specific attributes.
- Unique active SKU and barcode constraints per business.
- Search over product information, category/brand filters, product attribute filters, price and creation-date filters, sorting, and server-side pagination.
- List and card layouts, with the selected layout remembered per browser user and business.
- Opening stock and later stock adjustments written as stock movement records.
- Product detail pages with batch and movement history.
- Pharmacy batches and expiry dates, including batch association for pharmacy stock adjustments.

Stock on hand is calculated from stock movements. Editing product details does not rewrite stock history. Product fields for other industries store descriptive attributes, but do not by themselves implement the corresponding advanced operational workflows.

### Business settings

Owners can update business profile details and preferences and manage module availability. Disabling an optional module does not delete its existing records. Module changes are authorized through a database function.

## How BizAssist works

1. **Register:** Supabase Auth creates the account. User profile information is stored by a database trigger.
2. **Verify:** Supabase sends an email link back to the application's auth callback.
3. **Set up a business:** Onboarding gathers industry, profile, and operating preferences. A server action validates the form and calls the transactional onboarding function.
4. **Open a workspace:** The server loads the business only after checking the user's Supabase session and membership. The user can switch to another business they belong to.
5. **Manage products and stock:** Authorized business roles can create products and stock movements. Server actions and PostgreSQL functions check role and module permissions.
6. **View current business data:** Dashboard and inventory queries include the active `business_id`; PostgreSQL RLS provides a second access boundary.

### Main application routes

| Route | Purpose |
| --- | --- |
| `/` | Sends signed-in users to a workspace or onboarding. |
| `/signup` | Creates an account. |
| `/login` | Signs in an existing account. |
| `/forgot-password` | Starts email or configured phone recovery. |
| `/reset-password` | Changes a password with a valid recovery session. |
| `/auth/callback` | Completes email verification/sign-in callback. |
| `/auth/recovery-callback` | Completes the email recovery callback. |
| `/onboarding` | Creates a new business profile. |
| `/business/[businessId]` | Displays the business dashboard and settings. |
| `/business/[businessId]/inventory` | Searches and manages the product catalog. |
| `/business/[businessId]/inventory/new` | Creates a product. |
| `/business/[businessId]/inventory/[productId]` | Displays product, batch, and stock movement details. |
| `/business/[businessId]/inventory/[productId]/edit` | Edits product details. |

## Technology

Verified from `package.json` and application source:

| Technology | Use |
| --- | --- |
| Next.js 15 App Router | Web application, server-rendered pages, route handlers, and server actions. |
| React 19 | User interface components. |
| TypeScript 5 | Application types and static checks. |
| Supabase Auth, `@supabase/ssr`, `@supabase/supabase-js` | Authentication and server/browser Supabase clients. |
| Supabase PostgreSQL | Business, module, product, and inventory data; SQL migrations, RLS, and database functions. |
| Tailwind CSS 3 and PostCSS | Styling. |
| Zod | Server-side input validation. |
| Lucide React | Icons. |

The repository does **not** currently use shadcn/ui, React Hook Form, TanStack Table, or Recharts.

## Project structure

```text
.
├── middleware.ts                     # Supabase session refresh / route middleware
├── src/
│   ├── app/
│   │   ├── auth/                      # Auth and recovery callback route handlers
│   │   ├── business/                  # Workspace, settings, and inventory pages/actions
│   │   ├── forgot-password/           # Recovery request UI and actions
│   │   ├── login/                     # Sign-in page and actions
│   │   ├── onboarding/                # Business setup flow and actions
│   │   ├── reset-password/            # Password update page and action
│   │   ├── signup/                    # Registration page and action
│   │   ├── globals.css                # Global styles and Tailwind directives
│   │   ├── layout.tsx                 # Root layout and metadata
│   │   └── page.tsx                   # Root redirect
│   ├── components/
│   │   ├── auth/                      # Shared authentication components
│   │   └── business/                  # Business shell and switcher
│   ├── lib/
│   │   ├── auth/                      # Validation and signed recovery session
│   │   ├── supabase/                  # Supabase server and middleware clients
│   │   ├── authz.ts                   # Business role/module authorization helpers
│   │   ├── business-context.ts        # Authenticated business context loader
│   │   ├── industries.ts              # Industry catalog
│   │   └── industry-experience.ts     # Industry fields and navigation configuration
│   └── types/                         # Shared TypeScript declarations
├── supabase/migrations/               # Ordered PostgreSQL schema and policy migrations
├── .env.example                       # Local environment template if present in checkout
├── next.config.ts
├── postcss.config.mjs
├── tailwind.config.ts
├── tsconfig.json
└── package.json
```

There is currently no `supabase/config.toml`, `public/` asset directory, or repository `LICENSE` file.

## Getting started

### Prerequisites

- Node.js 20 or newer (npm is used; `package-lock.json` is committed).
- Git.
- A Supabase account and project.

### Clone and install

Replace the example repository URL with the URL for your checkout:

```bash
git clone https://github.com/OWNER/REPOSITORY.git BizAssist
cd BizAssist
npm ci
```

For a local copy of this repository, run `npm ci` from its root directory.

### Environment variables

Create `.env.local` in the project root. If `.env.example` exists in your local checkout, you can copy it first:

```bash
cp .env.example .env.local
```

This repository's `.gitignore` excludes `.env.example`, so that file is not guaranteed to be present in a fresh clone. If it is missing, create `.env.local` manually with:

```dotenv
NEXT_PUBLIC_SUPABASE_URL=https://YOUR_PROJECT_REF.supabase.co
NEXT_PUBLIC_SUPABASE_ANON_KEY=YOUR_PUBLISHABLE_OR_ANON_KEY
NEXT_PUBLIC_SITE_URL=http://localhost:3000
RECOVERY_SESSION_SECRET=YOUR_RANDOM_SERVER_SECRET
```

| Variable | Required? | Where it comes from / use |
| --- | --- | --- |
| `NEXT_PUBLIC_SUPABASE_URL` | Yes | Supabase Dashboard → Project Settings → API. Public project URL used to connect to Supabase. |
| `NEXT_PUBLIC_SUPABASE_ANON_KEY` | Yes | Supabase Dashboard → Project Settings → API. Use the publishable key or legacy anon key. It is a public client key; database access must remain protected by RLS. |
| `NEXT_PUBLIC_SITE_URL` | Recommended | Public base URL for auth email redirects. Local development uses `http://localhost:3000`; set the deployed application origin in production. |
| `RECOVERY_SESSION_SECRET` | Yes for password recovery | Private server-only signing key for the short-lived recovery cookie. Generate a random value at least 32 characters long, for example with `openssl rand -hex 32`. Never expose it to client code or commit it. |

The Supabase URL and publishable/anon key are intentionally public, but they are not substitutes for database security. Never use or expose a Supabase service-role key in this application.

### Configure Supabase and apply migrations

1. Create a Supabase project and copy its project URL and publishable/anon key into `.env.local`.
2. Apply the SQL migrations in `supabase/migrations/` in timestamp order:

   - `202611260001_universal_industry_onboarding.sql` — profiles, business types, modules, businesses, memberships, onboarding function, and initial RLS policies.
   - `202611270001_profile_phone_for_auth.sql` — profile phone field and auth profile trigger update.
   - `202611280001_inventory_foundation.sql` — product catalog, warehouses, batches, stock movement ledger, inventory view, and inventory RPCs/policies.

   This repository has migration files but no `supabase/config.toml`. To use the Supabase CLI, initialize and link the local project, preview the remote changes, then apply them:

   ```bash
   npx supabase init
   npx supabase login
   npx supabase link --project-ref YOUR_PROJECT_REF
   npx supabase db push --dry-run --remote
   npx supabase db push --remote
   ```

   Review the dry-run before pushing. If the remote database already has schema changes made manually or migrations were applied outside the CLI, reconcile the remote schema and migration history first. Never reset a database containing data just to resolve migration history. See the [Supabase database migration guide](https://supabase.com/docs/guides/deployment/database-migrations).

3. In Supabase Auth, enable email/password sign-in. Configure the local Site URL as `http://localhost:3000` and add these redirect URLs:

   ```text
   http://localhost:3000/auth/callback
   http://localhost:3000/auth/recovery-callback
   ```

4. To enable phone recovery, configure Supabase Phone Auth and a real SMS provider. The application requires a verified Supabase Auth phone identity; a number stored as business/profile contact information is not enough.
5. Start the development server:

   ```bash
   npm run dev
   ```

6. Visit [http://localhost:3000](http://localhost:3000).

### Production build

Configure production environment variables and matching Supabase Auth Site URL/redirect URLs, then run:

```bash
npm run build
npm start
```

## Database architecture

All application data uses one Supabase PostgreSQL database. The current migrations define these tables:

| Table group | Tables | Purpose |
| --- | --- | --- |
| User and industry catalog | `profiles`, `business_types`, `industry_modules`, `industry_module_types` | User profile details and the supported business/module catalog. |
| Business tenancy | `businesses`, `business_categories`, `business_members`, `business_invitations`, `business_modules` | Business profiles, category selection, membership/roles, invitations, and per-business module settings. |
| Product and stock | `product_categories`, `products`, `warehouses`, `product_batches`, `stock_movements` | Tenant-scoped product data and append-only inventory changes. |

Important relationships:

- `businesses.business_type` points to the primary business type.
- `business_categories` stores primary and additional categories for a business.
- `business_members` links Supabase Auth users to businesses and records their role.
- `business_modules` stores enabled module state for each business.
- Inventory records carry a `business_id`; composite foreign keys keep related categories, products, warehouses, and batches within the same business.
- `product_inventory` is a database view that derives on-hand quantity and stock status from stock movements. The dashboard summary is returned by `business_inventory_summary`.
- `create_business_onboarding`, product write functions, and stock adjustment functions perform authorized database operations.

The migration files are the source of truth for documented schema details. Do not create duplicate tables when extending the schema; add a new migration and keep business-owned data scoped by `business_id`.

## Security

### Implemented

- Supabase Auth provides account identity and sessions.
- Supabase server clients use the signed-in user's session; privileged business mutations re-check identity, role, and module access.
- Core business and inventory tables enable PostgreSQL Row Level Security. Read policies scope business records to members; sensitive changes are performed through restricted database functions.
- Database functions use a fixed search path and check membership/roles before changing business data.
- Password recovery validates the Supabase user session and a signed, HTTP-only, short-lived recovery cookie before updating a password. The cookie uses `RECOVERY_SESSION_SECRET`.
- Environment files are ignored by Git. Service-role credentials are not used in browser code.

### Before production use

The project is still under development. Review and test all RLS policies and authorization paths against real roles and multiple businesses, add automated integration/security tests, and complete operational workflows before relying on the application for business-critical records. Regulatory workflows (including pharmacy compliance) are not implemented by this foundation.

## Development commands

```bash
npm run dev       # Start the development server
npm run lint      # Run ESLint
npx tsc --noEmit  # Run TypeScript checks
npm run build     # Create a production build
npm start         # Serve the production build
```

## Roadmap

Only incomplete areas are listed here:

1. **Business operations:** customer and supplier records, purchases, sales/POS, invoices, returns, refunds, and payment tracking.
2. **Finance:** expenses, customer/supplier balances, accounting, reconciliation, and financial reports.
3. **Advanced inventory:** product variants, serial/IMEI-level devices, warehouse transfers, and industry-specific stock workflows.
4. **Industry operations:** pharmacy prescriptions/compliance, restaurant orders/tables/kitchen/recipes, e-commerce fulfillment, and distributor/dealer/route management.
5. **People and insights:** employee workflows, notifications, Bengali language support, and analytics based on completed operational data.
6. **Quality and integrations:** automated authorization/RLS tests, broader responsive review, and real third-party integrations where needed.

## Contributing

Contributions are welcome. Before opening a pull request:

1. Fork the repository and create a focused feature branch.
2. Make the change without committing secrets or generated credentials.
3. Run `npm run lint`, `npx tsc --noEmit`, and `npm run build`.
4. Add or update database migrations for schema changes and preserve business-level RLS.
5. Open a pull request describing the behavior changed and how it was verified.

## License

No license has been specified yet.