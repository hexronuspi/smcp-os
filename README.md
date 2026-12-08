# mobap — SMCP

For any feedback or contact: hello@celestimperium.com

## What you need

1. **A server** — [Railway](https://railway.app) works.
2. **A database** — [Supabase](https://supabase.com) works.
3. **An Android phone** — works on Samsung.

```
server/              shared base server (Dart) — all apps connect here   (.env: HOST, PORT, API_KEY)
apps/smcp/     Flutter app                                         (.env: SERVER_URL, API_KEY)
  lib/ui/            screens & widgets  ("frontend")
  lib/data/          API client + models talking to server ("backend" layer)
```

| Command      | What it does                                         |
|--------------|------------------------------------------------------|
| `make dev`   | server + app in a Linux window (press `q` or Ctrl+C) |
| `make server`| server only                                          |
| `make app`   | app only (Linux window)                              |
| `make phone` | run on a USB Android phone                           |
| `make apk`   | build release APKs → `apps/smcp/build/app/outputs/flutter-apk/` |

While `make dev` runs: press `r` for hot reload, `R` for hot restart.
Add another app: `flutter create` it under `apps/`, give it a `.env`, run with `make dev APP=<name>`.
