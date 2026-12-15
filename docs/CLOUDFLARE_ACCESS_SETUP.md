# Cloudflare Zero Trust Access Setup

Lock `https://term.<yourdomain>` (and optionally `https://ide.<yourdomain>` in Phase 3) behind **Cloudflare Zero Trust Access** so unauthenticated internet requests are rejected at Cloudflare's edge **before** any traffic ever reaches your laptop.

---

## 1. Prerequisites

- A free Cloudflare account with your domain's DNS managed by Cloudflare.
- Phase 2 setup completed (`otter setup --domain <yourdomain>`), creating the DNS route `term.<yourdomain>` → your named `otter` tunnel.
- Cloudflare Zero Trust enabled on your account (Free plan supports up to 50 users; note Cloudflare may ask for a payment method on file even for the \$0 Free tier).

---

## 2. Dashboard Walkthrough (Recommended)

1. Open the **Cloudflare One / Zero Trust Dashboard** (`one.dash.cloudflare.com`).
2. Navigate to **Access → Applications → Add an application → Self-hosted**.
3. Configure the application:
   - **Application name:** `Otter Terminal`
   - **Session Duration:** `24 hours` (or `12 hours`)
   - **Application domain:**
     - **Subdomain:** `term`
     - **Domain:** `<yourdomain>`
4. Under **Identity providers**, ensure **One-time PIN** is enabled (or enable GitHub / Google OAuth under **Settings → Authentication → Login methods**).
5. Create an **Access Policy**:
   - **Policy name:** `Allow Owner Only`
   - **Action:** `Allow`
   - **Include rule:** **Emails** → enter **your personal email address only** (e.g. `you@example.com`).
6. Save the application.

---

## 3. Verify the Edge Gate

From a terminal or phone, confirm that unauthenticated requests stop at Cloudflare Edge with a `302` redirect to `cloudflareaccess.com`:

```bash
curl -I https://term.<yourdomain>
# Expected: HTTP/2 302
# location: https://<team-name>.cloudflareaccess.com/cdn-cgi/access/login/...
```

Then open `https://term.<yourdomain>` in your phone browser:
1. Enter your allowlisted email and submit the 6-digit One-Time PIN sent to your inbox.
2. Once Cloudflare sets the `CF_Authorization` cookie, you will reach `ttyd`'s Basic Auth prompt (Ring 4 defense-in-depth).

---

## 4. Optional: API Automation Snippet

If you prefer provisioning via the Cloudflare API instead of the dashboard, create a scoped API Token (`Account:Access: Apps and Policies:Edit`) and find your `CF_ACCOUNT_ID` in the Cloudflare dashboard URL:

```bash
export CF_ACCOUNT_ID="your-account-id"
export CF_API_TOKEN="your-scoped-api-token"
export OTTER_HOSTNAME="term.example.com"
export OWNER_EMAIL="you@example.com"

# 1. Create the Self-Hosted Access Application
APP_ID="$(curl -fsSL -X POST \
  "https://api.cloudflare.com/client/v4/accounts/${CF_ACCOUNT_ID}/access/apps" \
  -H "Authorization: Bearer ${CF_API_TOKEN}" \
  -H "Content-Type: application/json" \
  --data "{
    \"name\": \"Otter Terminal\",
    \"domain\": \"${OTTER_HOSTNAME}\",
    \"type\": \"self_hosted\",
    \"session_duration\": \"24h\"
  }" | grep -Eo '"id":"[^"]+"' | head -n 1 | cut -d'"' -f4)"

# 2. Attach an Allow policy restricted to your email
curl -fsSL -X POST \
  "https://api.cloudflare.com/client/v4/accounts/${CF_ACCOUNT_ID}/access/apps/${APP_ID}/policies" \
  -H "Authorization: Bearer ${CF_API_TOKEN}" \
  -H "Content-Type: application/json" \
  --data "{
    \"name\": \"Allow Owner Only\",
    \"decision\": \"allow\",
    \"precedence\": 1,
    \"include\": [{\"email\": {\"email\": \"${OWNER_EMAIL}\"}}]
  }"
```

---

## 5. Optional: Single-Login Mode (`--no-basic-auth`)

By default, Otter keeps `ttyd` HTTP Basic Auth enabled alongside Cloudflare Access ("two locked doors"). Once you have verified Cloudflare Access redirects unauthenticated requests (`curl -I` returns `302`), if you want to skip the second browser password prompt on mobile, re-run:

```bash
./bin/otter setup --domain <yourdomain> --skip-login --no-basic-auth
```

Only use `--no-basic-auth` when Cloudflare Access is actively enforcing an email/IdP policy on `term.<yourdomain>`.

---

## 6. Phase 3: Protecting `ide.<yourdomain>` (`code-server`)

When you run `otter ide enable`, Otter adds a second subdomain (`ide.<yourdomain>`) alongside `term.<yourdomain>` (unless you pass `--replace-terminal`).

Before opening `https://ide.<yourdomain>` on mobile data:
1. In **Cloudflare One → Access → Applications**, either:
   - Add a second Self-Hosted Application for `ide.<yourdomain>` with the same **Allow Owner Only** email/IdP policy, **or**
   - Use a wildcard/multi-hostname policy if your plan supports covering both `term.<yourdomain>` and `ide.<yourdomain>`.
2. Verify that `curl -I https://ide.<yourdomain>` returns a `302` redirect to `*.cloudflareaccess.com`.
3. Never expose `ide.<yourdomain>` without Cloudflare Access—`code-server` gives full workspace editing and integrated terminal execution.
