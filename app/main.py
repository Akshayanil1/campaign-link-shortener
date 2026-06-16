import hashlib
import time
from datetime import datetime, timezone

from fastapi import FastAPI, Request, HTTPException, Response
from fastapi.responses import JSONResponse
from pydantic import BaseModel, HttpUrl
import redis.asyncio as aioredis

from app.config import REDIS_URL
from app.encoding import encode_base62

app = FastAPI(title="Campaign Link Shortener", version="1.0.0")

redis_client: aioredis.Redis | None = None

@app.on_event("startup")
async def startup():
    global redis_client
    redis_client = aioredis.from_url(REDIS_URL, decode_responses=True)

@app.on_event("shutdown")
async def shutdown():
    if redis_client:
        await redis_client.aclose()

def generate_short_code(url: str) -> str:
    timestamp = str(time.time_ns()).encode()
    url_bytes = url.encode()
    h = hashlib.sha256(timestamp + url_bytes).digest()
    num = int.from_bytes(h[:8], "big")
    return encode_base62(num)[:7]

class CreateLinkRequest(BaseModel):
    url: HttpUrl
    campaign: str | None = None
    expires_in_seconds: int | None = None

@app.post("/api/links", status_code=201)
async def create_link(body: CreateLinkRequest):
    url_str = str(body.url)
    existing = await redis_client.get(f"url:{url_str}")
    if existing:
        short_code = existing
    else:
        for _ in range(10):
            short_code = generate_short_code(url_str + str(time.time_ns()))
            if not await redis_client.exists(f"link:{short_code}"):
                break
        else:
            raise HTTPException(status_code=500, detail="Could not generate unique code")

        pipe = redis_client.pipeline()
        pipe.set(f"link:{short_code}", url_str)
        pipe.set(f"url:{url_str}", short_code)
        await pipe.execute()

    metadata = {
        "created_at": datetime.now(timezone.utc).isoformat(),
        "short_code": short_code,
        "destination": url_str,
    }
    if body.campaign:
        metadata["campaign"] = body.campaign
    await redis_client.hset(f"meta:{short_code}", mapping=metadata)

    if body.expires_in_seconds:
        await redis_client.expire(f"link:{short_code}", body.expires_in_seconds)
        await redis_client.expire(f"meta:{short_code}", body.expires_in_seconds)

    return JSONResponse({
        "short_code": short_code,
        "short_url": f"/{short_code}",
        "destination": url_str,
        "campaign": body.campaign,
    })

@app.get("/{short_code}")
async def redirect(short_code: str, request: Request, response: Response):
    url = await redis_client.get(f"link:{short_code}")
    if not url:
        raise HTTPException(status_code=404, detail="Link not found or expired")

    ua = request.headers.get("user-agent", "unknown")
    referrer = request.headers.get("referer", "direct")
    device = "mobile" if any(x in ua.lower() for x in ["mobile", "android", "iphone"]) else "desktop"
    campaign = await redis_client.hget(f"meta:{short_code}", "campaign") or "none"

    pipe = redis_client.pipeline()
    pipe.hincrby(f"analytics:{short_code}", "clicks", 1)
    pipe.hincrby(f"analytics:{short_code}", f"device:{device}", 1)
    pipe.hincrby(f"analytics:{short_code}", f"referrer:{referrer}", 1)
    pipe.hincrby(f"analytics:{short_code}", f"campaign:{campaign}", 1)
    pipe.execute()

    return Response(status_code=302, headers={"Location": url})

@app.get("/api/links/{short_code}/analytics")
async def get_analytics(short_code: str):
    url = await redis_client.get(f"link:{short_code}")
    if not url:
        raise HTTPException(status_code=404, detail="Link not found")

    meta = await redis_client.hgetall(f"meta:{short_code}")
    analytics = await redis_client.hgetall(f"analytics:{short_code}")
    return JSONResponse({"meta": meta, "analytics": analytics})

@app.get("/api/links")
async def list_links():
    keys = []
    async for key in redis_client.scan_iter("link:*"):
        keys.append(key)
    links = []
    for key in keys:
        code = key.split(":", 1)[1]
        url = await redis_client.get(key)
        meta = await redis_client.hgetall(f"meta:{code}")
        links.append({"short_code": code, "destination": url, "meta": meta})
    return JSONResponse(links)

@app.get("/api/health")
async def health():
    try:
        await redis_client.ping()
        return JSONResponse({"status": "ok", "redis": "connected"})
    except Exception:
        return JSONResponse({"status": "degraded", "redis": "disconnected"}, status_code=503)
