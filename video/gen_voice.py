"""Voice-over for the demo video: one mp3 per scene with en-US-AndrewMultilingualNeural (edge-tts), plus word
timings (WordBoundary) for the burned-in captions. Writes public/vo/<id>.mp3 and src/timeline.json."""
import asyncio, json, subprocess, sys
import edge_tts

VOICE = "en-US-AndrewMultilingualNeural"
RATE = sys.argv[1] if len(sys.argv) > 1 else "+4%"
scenes = json.load(open("script.json", encoding="utf-8"))


def duration(path):
    out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", path],
                         capture_output=True, text=True).stdout
    return float(out.strip())


async def one(s):
    for attempt in range(8):
        try:
            return await _one(s)
        except Exception as e:  # the free service drops connections now and then
            print(f"  {s['id']}: retry {attempt + 1} ({type(e).__name__})")
            await asyncio.sleep(3 + attempt * 2)
    raise SystemExit(f"voice failed for {s['id']}")


async def _one(s):
    c = edge_tts.Communicate(s["text"], VOICE, rate=RATE, boundary="WordBoundary")
    words = []
    path = f"public/vo/{s['id']}.mp3"
    with open(path, "wb") as f:
        async for ch in c.stream():
            if ch["type"] == "audio":
                f.write(ch["data"])
            elif ch["type"] == "WordBoundary":
                words.append({"t": ch["offset"] / 1e7, "d": ch["duration"] / 1e7, "w": ch["text"]})
    return {"id": s["id"], "text": s["text"], "audio": f"vo/{s['id']}.mp3", "dur": duration(path), "words": words}


async def main():
    import os
    os.makedirs("public/vo", exist_ok=True)
    out = [await one(s) for s in scenes]
    json.dump(out, open("src/timeline.json", "w", encoding="utf-8"), indent=1)
    tot = 0
    for o in out:
        print(f"{o['id']:9s} {o['dur']:6.2f}s  {len(o['words'])} words")
        tot += o["dur"]
    print(f"voice total {tot:.1f}s")


asyncio.run(main())
