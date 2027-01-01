# Relay

A small server that hands a meal from the app to the user's own Claude routine, and the answer back. A routine can be started from outside, but it takes only text and returns no answer. So both need a place to meet.

```
app ── sign-in ──> POST /meals ──────────> id, ticket
app ── routine token ──> Claude: "meal <id> ticket <ticket>"
routine ── ticket ──> GET /work/<id>, its photos ──> PUT /work/<id>/answer
app ── sign-in ──> GET /meals/<id> ──────> the answer
```

- The app starts the routine, so the relay never sees a Claude token.
- A ticket opens one meal and nothing else.
- Photos go once there is an answer. Everything goes after a day.
- One account can send 80 meals a day, hold 30 MB and fetch 60 MB a day.

## Run your own

```bash
go test ./... && go run .
```

| Variable | Default | What |
| --- | --- | --- |
| `ACCOUNTS_URL` | `https://accounts.transbay.dev` | Who issues the sign-in tokens: ES256, audience `transbay` |
| `ACCOUNTS_KEYS_URL` | the address above and `/.well-known/jwks.json` | Its public keys |
| `DATA_FOLDER` | `data` | Put it on a volume, so that answers outlive a restart |
| `MONTHLY_BUDGET_DOLLARS` | `0.40` | It adds up its own cost at Railway's prices. It answers 429 from 5 cents below this sum, and stops listening until the next month once it is spent |
| `PORT` | `8080` | |

On Railway: set the root folder to `relay`, add a 0.5 GB volume at `/data`, and turn on Serverless so that it sleeps. Then put its address in `app/Config/Local.xcconfig` as `RELAY_URL`. The app comes set to ours, `https://api.transbay.dev/tare`, which the transbay.dev server passes on to it.
