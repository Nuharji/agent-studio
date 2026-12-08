import json, sys, base64, urllib.request, time
out, seed, prompt = sys.argv[1], int(sys.argv[2]), sys.argv[3]
neg = sys.argv[4] if len(sys.argv) > 4 else ""
body = {"prompt": prompt, "negative_prompt": neg, "seed": seed, "width": 1024, "height": 1024,
        "steps": 8, "guidance_scale": 1.0, "batch_size": 1}
if len(sys.argv) > 5:   # img2img/inpaint: init image + mask
    body["init_images"] = [base64.b64encode(open(sys.argv[5], "rb").read()).decode()]
    body["strength"] = float(sys.argv[7]) if len(sys.argv) > 7 else 0.75
    if len(sys.argv) > 6 and sys.argv[6] != "-":
        body["mask"] = base64.b64encode(open(sys.argv[6], "rb").read()).decode()
url = "http://127.0.0.1:7860/sdapi/v1/" + ("img2img" if "init_images" in body else "txt2img")
t = time.time()
req = urllib.request.Request(url, data=json.dumps(body).encode(), headers={"Content-Type": "application/json"})
res = json.load(urllib.request.urlopen(req, timeout=600))
open(out, "wb").write(base64.b64decode(res["images"][0]))
print(out, f"{time.time()-t:.0f}s")
