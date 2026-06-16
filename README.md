# Campaign Link Shortener & Analyzer

A high-speed URL shortener built for active ad campaigns and real-time traffic routing. Offloads redirect logic to Redis for sub-millisecond lookups while tracking analytics asynchronously.

## Architecture

```
┌──────────┐     ┌───────────────┐     ┌───────────┐
│  Nginx   │────▶│  FastAPI App  │────▶│   Redis   │
│  :80     │     │  :8000        │     │  :6379    │
└──────────┘     └───────────────┘     └───────────┘
    Gateway         Hash generation      In-memory store
    Load balance    Redirection logic    Analytics counters
                    Analytics API        Click tracking
```

- **Nginx**: High-throughput gateway, proxy passes to FastAPI
- **FastAPI**: Management endpoints, generates Base62 short codes
- **Redis**: Redirect lookups (Strings), analytics (Hashes with HINCRBY)

## Quick Start

```bash
docker compose up --build
```

The API is available at `http://localhost` (via Nginx) or `http://localhost:8000` (direct).

## API Endpoints

### Create a short link
```bash
curl -X POST http://localhost/api/links \
  -H "Content-Type: application/json" \
  -d '{"url":"https://example.com","campaign":"summer_sale"}'
```

Response:
```json
{
  "short_code": "aB3xK9m",
  "short_url": "/aB3xK9m",
  "destination": "https://example.com",
  "campaign": "summer_sale"
}
```

### Follow a redirect
```bash
curl -v http://localhost/aB3xK9m
# Returns HTTP 302 with Location header
```

### View analytics
```bash
curl http://localhost/api/links/aB3xK9m/analytics
```

Response:
```json
{
  "meta": {"campaign": "summer_sale", "created_at": "..."},
  "analytics": {"clicks": "42", "device:desktop": "30", "device:mobile": "12"}
}
```

### List all links
```bash
curl http://localhost/api/links
```

### Health check
```bash
curl http://localhost/api/health
```

## Run Benchmark

```bash
bash scripts/benchmark.sh [requests] [concurrency]
```

Defaults: 100 requests, concurrency 10.

## Project Structure

```
.
├── app/
│   ├── __init__.py
│   ├── main.py          # FastAPI routes
│   ├── config.py        # Redis URL config
│   └── encoding.py      # Base62 encode/decode
├── scripts/
│   └── benchmark.sh     # Performance test suite
├── nginx.conf           # Nginx reverse proxy config
├── Dockerfile
├── docker-compose.yml
├── requirements.txt
└── README.md
```

## Tech Stack

- Python 3.12 / FastAPI / Uvicorn
- Redis 7 (Strings + Hashes)
- Nginx (reverse proxy)
- Docker Compose
