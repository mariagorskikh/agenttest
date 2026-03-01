# CrewAI Research Agent

A research assistant powered by CrewAI that uses a two-agent team to research topics and produce clear summaries.

## How it works

1. **Researcher agent** — gathers information on your topic (uses web search if SERPER_API_KEY is set, otherwise relies on LLM knowledge)
2. **Writer agent** — takes the research and produces a well-structured summary

## API

- `POST /chat` — `{"message": "your research topic"}` → `{"response": "summary"}`
- `GET /health` — health check
- `GET /` — agent info

## Environment variables

- `OPENAI_API_KEY` (required) — GPT-4o
- `SERPER_API_KEY` (optional) — enables web search via SerperDev

## Run locally

```bash
export OPENAI_API_KEY=sk-...
pip install -r requirements.txt
python main.py
```
