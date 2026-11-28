# Rules for coding agents in this repo

- Production holds customer bookings. Never run destructive or irreversible commands
  against production unless the user explicitly asks for it.
- Prefer the smallest change that fixes the problem.
