# Primary alarm

GitHub Actions is not the alarm. From 2026-11-17 03:19 UTC through 2026-12-14 10:08 UTC the workflow ran **71** times (70 scheduled, 1 manual). A five-minute cron over that span would have run about **7,858** times. The shortest gap was 3.9 hours, the median gap was 8.6 hours, and the longest gap was 25.4 hours. Four of those runs failed, all on 2026-11-18 and 2026-11-19, and each failure was HTTP 530 from Cloudflare (origin unreachable). A separate watcher reported MCP health-check timeouts around 2026-12-10 03:45 UTC (9 Dec, 10:45 PM ET). The nearest GitHub run was 2026-12-10 03:34 UTC, and it succeeded, so that timeout never became a failed workflow.

Use an external checker that runs on its own schedule, from outside both GitHub and Cloudflare. Cloudflare already fronts both hosts, and standalone Cloudflare Health Checks are not on the Free plan (they start on Pro). A check that runs on Cloudflare's edge is also the wrong vantage for a 530, which is Cloudflare failing to reach the origin. UptimeRobot's free tier checks every 5 minutes and has no official Terraform provider.

**Better Stack is the primary alarm.** The free plan includes 10 monitors, email, and a 3-minute interval, with no credit card. Monitors are defined with the official `BetterStackHQ/betterstack` provider in [`betterstack/`](betterstack/).

The GitHub workflow stays as a secondary, deeper check: public homepage, `/healthz` (falling back to `/health` while readiness is not deployed), a real MCP `initialize`, and one cheap `ic_get_section` of IC 1-1-1-1. It does not run the full-text `ic_search`, which was the slow call.

## What the monitors check

| Monitor | URL | Type | State after apply |
| --- | --- | --- | --- |
| Open Indiana Law website | `https://openindianalaw.org/` | keyword `Open Indiana Law`, HTTP 2xx | active, every 180s, 15s timeout |
| Open Indiana Law MCP health | `https://mcp.openindianalaw.org/health` | keyword `"ok":true` (the substring, case-insensitive; the space after the colon matters) | active, every 180s, 15s timeout |
| Open Indiana Law MCP readiness | `https://mcp.openindianalaw.org/healthz` | HTTP 2xx | **paused** until `/healthz` is deployed |

An incident opens only if the check is still failing 180 seconds after the first failure, so one blip does not page. Email is the free-plan channel. SMS, phone calls, multi-region checks, and SSL expiry alerts are paid; this config does not turn them on.

## Setup with Terraform

Do this once. It creates the monitors. It does not merge anything in GitHub.

1. Create a Better Stack account at <https://betterstack.com> and confirm the email. The free plan needs no credit card.
2. In Better Stack, open **Settings → API tokens** and create a token:
   - Prefer an **Incidents** team token if the UI offers product-scoped tokens. That token can manage uptime monitors.
   - A **global** token also works. Copy the team id from the Better Stack URL (`t` followed by digits, such as `t123`).
3. Copy the token into a password manager. Do not commit it, do not put it in `terraform.tfvars`, and do not pass it with `-var`.
4. Install Terraform 1.5 or newer.
5. In a shell:

```bash
cd uptime/betterstack
export BETTERSTACK_API_TOKEN="paste-the-token-here"
# Only for a global token that can see more than one team:
# export TF_VAR_team_id="t123"
terraform init
terraform plan
terraform apply
```

6. In **Monitors**, confirm three rows: the website and MCP health show **Up** within about 3 minutes, and MCP readiness shows **Paused**.
7. Whitelist `@betterstack.com` so incident mail stays in the inbox. On a solo team you are the primary responder; leave **Notify the primary responder** and **E-mail** on. Do not enable SMS or phone calls unless you upgrade.

If `terraform apply` returns **422** with `unauthorized_attributes`, the plan rejected one field. Delete that field from `monitors.tf` (common ones: `confirmation_period`, `request_timeout`) and apply again. Do not lower `check_frequency` below 180 on the free plan.

## Same monitors in the dashboard

Use this only if you cannot run Terraform. The files in `betterstack/` are the source of truth; a dashboard-only setup will drift from them.

For each monitor: **Monitors → Create monitor**.

1. **Website.** URL `https://openindianalaw.org/`. **Alert us when** → **URL doesn't contain keyword**. Keyword `Open Indiana Law`. **How should we escalate incidents?** → **Notify the primary responder**. Channel **E-mail** only. Under advanced settings set the check frequency to **3 minutes** and the request timeout to **15 seconds**. Create the monitor.
2. **MCP health.** URL `https://mcp.openindianalaw.org/health`. Keyword `"ok":true` (include the quotes). Same escalation, frequency, and timeout.
3. **MCP readiness.** URL `https://mcp.openindianalaw.org/healthz`. Leave the alert on HTTP status (2xx), not a keyword. Create it, then open the monitor and **pause** it. It must stay paused until the next section.

Keyword checks are case-insensitive. A space in `"ok": true` would not match today's body, which is `{"ok":true,...}`.

## When `/healthz` is deployed

The indiana-code service did not serve `/healthz` on 2026-12-14 (`HTTP 404`, body `Not Found`). There was no open pull request adding it yet. The GitHub script already requests it and, on 404 or 405, falls back to `/health` and requires `{"ok":true}`.

After the endpoint is live:

```bash
curl -fsS -m 10 https://mcp.openindianalaw.org/healthz
```

A passing readiness body is HTTP 200 and any of: empty, a plain `ok` / `ready` / `healthy`, or JSON with `ok: true`, `ready: true`, or `status` of `ok`, `ready`, `healthy`, `up`, or `pass`. `ok: false` or `ready: false` fails. HTTP 503 fails and does not fall back.

Then set `paused = false` on `betterstack_monitor.mcp_readiness` and run `terraform apply`. Until that apply, Better Stack still alarms on `/health`.

## Prove that email arrives

Do this once, then put the URL back. Budget about 6 minutes, because the confirmation window is 180 seconds.

1. **Monitors → Open Indiana Law website → Configure.**
2. Change the URL to `https://openindianalaw.org/status-alert-test-404` and save.
3. Wait for an incident email from `@betterstack.com`.
4. Change the URL back to `https://openindianalaw.org/` and save.
5. From `uptime/betterstack`, run `terraform apply` so the repo config overwrites the temporary URL.

Do not leave the 404 URL in place.

## What GitHub still does

`.github/workflows/check.yml` runs `scripts/check.sh` on a pull request, on a push to `main`, on **Run workflow**, and on the best-effort 5-minute schedule. The badge on the repository home is the last of those runs, which can be many hours late. Use Better Stack for the alarm.
