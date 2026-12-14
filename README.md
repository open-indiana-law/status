# Open Indiana Law status

[![check](https://github.com/open-indiana-law/status/actions/workflows/check.yml/badge.svg)](https://github.com/open-indiana-law/status/actions/workflows/check.yml)

Public checks for <https://openindianalaw.org> and the hosted MCP at <https://mcp.openindianalaw.org>. Unofficial service. Not legal advice. Verify every citation at the official source.

**Better Stack is the alarm.** GitHub's 5-minute schedule is not. From 17 Nov 2026 03:19 UTC through 14 Dec 2026 10:08 UTC that workflow ran 71 times (70 from the schedule, 1 manual) against about 7,858 five-minute ticks (median gap about 8.6 hours). A green badge means the last GitHub run passed, and that run can be many hours old. Setup, including the Terraform monitors, is in [uptime/README.md](uptime/README.md). No account or token is stored in this repo.

The GitHub workflow is a secondary, deeper check. It loads the public homepage, requests `GET /healthz` (on 404 or 405 it falls back to `GET /health` and requires `{"ok":true}`), performs an MCP `initialize`, then calls `ic_get_section` for IC 1-1-1-1. Timeouts are 10 seconds for HTTP and 15 seconds for MCP, with 3 attempts. It does not run a full-text search. Run history: <https://github.com/open-indiana-law/status/actions/workflows/check.yml>.
