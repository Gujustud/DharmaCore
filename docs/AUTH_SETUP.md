# DharmaCore authentication

## Overview

DharmaCore uses PocketBase **`users`** auth (same model as DharmaCore):

- Email + password login in the app
- Optional **`role`** on each user: `full` (default) or `jobs_only`
- Optional **`wiki_owner`** (bool): can read **owner-only** wiki pages
- Optional **`wiki_readonly`** (bool): can read the wiki but not create/edit/delete
- API rules enforce login; `jobs_only` cannot access `quotes` / `quote_line_items`

Wiki (`wiki_pages`): nested **parent** tree, markdown **body**, **visibility** `everyone` | `staff` | `owner`. `staff` is hidden from `jobs_only`. `owner` requires `wiki_owner`. Files in **attachments**.

Maintenance (`maintenance_records` + `maintenance_machines` + `maintenance_schedules`): any logged-in user can list/create/edit/delete. Machines are additive. Schedules alert due/overdue in-app (lead_days, default 7).

## PocketBase setup

1. Run migrations on your PocketBase instance (restart `pocketbase serve` so auth migrations apply, including `1777190000_users_admin_and_section_access.js`).
2. In Admin → **Collections → users**, create accounts (email + password) **or** use **Settings → Users** after step 3.
3. On **your** user, set **`is_admin` = true**, then **sign out and back in** so the app session picks it up. Only admins see Settings → Users.
4. Optional legacy: **role** = `jobs_only` still hides Quotes when section flags are unset. Prefer per-section checkboxes in Users.

### Section flags (`show_*` on `users`)

`nav_sections_configured` must be true before `show_*` is honored (PocketBase bools default to false). Until an admin saves the Users checkboxes, legacy defaults apply (all visible; Quotes hidden for `jobs_only`).

## Flutter

- `lib/auth_service.dart` — login, logout, role / section helpers (`canSeeSection`)
- `lib/login_screen.dart` — sign-in UI (autofill hints for password managers)
- `lib/auth_gate.dart` — wraps the app home until authenticated
- `lib/pocketbase_service.dart` — persists PocketBase auth via `AsyncAuthStore` + SharedPreferences (`pb_auth`), so sessions survive hard refresh
- `lib/users_admin_screen.dart` — Settings → Users (admin only)
- `lib/app_sections.dart` — section keys for nav checkboxes
- `lib/wiki_screen.dart` / `lib/wiki_edit_screen.dart` — wiki under Shop ERP
- `lib/maintenance_screen.dart` — maintenance records + machines under Shop ERP

## `jobs_only` (legacy)

Still used by PocketBase quote API rules. The Users editor sets `role` to `jobs_only` when Quotes is unchecked so those rules keep working. Prefer section checkboxes for new limits.
