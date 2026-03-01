# Maritime Test Agent

A minimal Flask agent for testing Maritime platform deployments from GitHub.

## Endpoints

- `GET /` — Agent info
- `GET /health` — Health check
- `POST /chat` — Echo chat (accepts `{"message": "..."}`)
- `POST /webhook` — Webhook receiver (echoes payload)

## Environment Variables

- `PORT` — Server port (default: 8080)
- `AGENT_NAME` — Optional agent display name
