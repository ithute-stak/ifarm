# Phase 2 · Pilot accounts

Use synthetic details. No email or SMS is sent. The email address is a login name, not evidence of mailbox ownership. An account is not proof of identity or legal farm ownership.

## First sign-in

1. Choose **Create account**. Select Farmer for your own farm workspace or Buyer to purchase produce or join another farm as an employee. Give the workspace a name. Use a unique test password of 15–128 characters.
2. Store the one-time recovery code privately. Anyone with the code and your email can replace your password. The application cannot display it later.
3. Farmers open Farm → Register a farm. Choose a public pickup area distinct from the private site. Create a stock lot before recording production. Buyers can search the market immediately.
4. Account shows your account ID, workspaces and preferred language. The language preference is saved. The current screens remain in English.
5. To recover an account choose Reset password on the sign-in screen. Enter the original email, saved code and a new password. Save the replacement code. Password changes and recovery end all existing sessions. No staff override exists if both the password and recovery code are lost.

## Assign access

Ask the intended person for their account ID under Account and confirm who they are through an independent channel. Only a farm owner can issue an invitation from Farm team. Select the role and, for a worker, exactly one site. Give the intended recipient the displayed code privately. They paste it under Account → Join workspace, then select Switch workspace. The code expires in 24 hours and is bound to their account ID. A replacement cancels any earlier pending code for that account in the same farm organisation.

| Role | Actions inside the selected workspace |
|---|---|
| Owner | Create farms, publish stock, manage orders, record production, create forecasts and manage team access |
| Manager | Same farm operations for all sites, without invitation or removal permissions |
| Worker | View assigned lot balances and record positive production only for the assigned site |
| Buyer | Search the marketplace, reserve offers and see that buyer workspace’s orders |

Team access is separate from a personal workspace. Sign-in always opens the original home workspace. Switch from Account after signing in. To change a staff assignment, remove access and issue a new invitation. Remove access revokes current sessions in that organisation. It leaves the former employee's independent account intact. The narrower worker interface does not expose farm orders or other sites. The general product catalogue and public search remain available via API.

## Architecture and limitations

- Apply Alembic revision 003 once with the migration owner. Test an encrypted snapshot before a real upgrade. Existing demo memberships and passes remain valid until expiry or revocation.
- Passwords use Argon2id through argon2-cffi. The API stores only digests of high-entropy bearer tokens, invite codes and recovery codes. Sessions expire after eight hours. Tokens stay in page memory. Refreshing the tab loses local state. Use Sign out to revoke the token server-side.
- PostgreSQL records registration, credential and team state behind narrowly granted database functions. The API login is trusted middleware and must not be exposed as a SQL endpoint. Restrict access to database administration, statement logs and backups.
- Fixed ten-minute limits apply to attempts by operation and login name, with a shared client-address ceiling. The local web proxy shares an address. Before production, add trusted edge rate limiting, tune for shared rural networks and expire obsolete limiter and session rows. Account registration conflicts can disclose that an address is registered.
- Before accepting real users, verify mailbox ownership, review local consent and privacy requirements, add MFA for privileged access, harden recovery, monitor abuse and configure TLS. Do not expose the pilot to the public internet.
- Flutter source supports login, workspace switching and logout. Use the web portal for sign-up, recovery and staff administration.
