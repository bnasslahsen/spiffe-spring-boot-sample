# Drives cna-platform's own web flow (sign in, launch a blueprint, provision, poll, destroy) so e2e runs need no browser.
import html.parser
import http.cookiejar
import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request

BASE = os.environ.get("CNA_URL", "https://34-62-195-237.nip.io")
USER = os.environ.get("CNA_USER", "admin")
PASSWORD = os.environ.get("CNA_PASSWORD")


class Inputs(html.parser.HTMLParser):
    def __init__(self):
        super().__init__()
        self.fields = {}

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == "input" and a.get("name") and a.get("type") not in ("radio", "submit", "checkbox"):
            self.fields[a["name"]] = a.get("value") or ""


def opener():
    jar = http.cookiejar.CookieJar()
    return urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))


def get(op, path):
    with op.open(BASE + path, timeout=60) as r:
        return r.geturl(), r.read().decode()


def post(op, path, data):
    req = urllib.request.Request(BASE + path, data=urllib.parse.urlencode(data).encode(), method="POST")
    with op.open(req, timeout=120) as r:
        return r.geturl(), r.read().decode()


def csrf(page):
    m = re.search(r'name="_csrf"\s+(?:type="hidden"\s+)?value="([^"]+)"', page) or re.search(r'value="([^"]+)"\s+name="_csrf"', page) \
        or re.search(r'<meta name="_csrf" content="([^"]+)"', page)
    if not m:
        raise SystemExit("no CSRF token on page")
    return m.group(1)


def login():
    if not PASSWORD:
        raise SystemExit("CNA_PASSWORD is not set")
    op = opener()
    _, page = get(op, "/login")
    url, _ = post(op, "/login", {"username": USER, "password": PASSWORD, "_csrf": csrf(page)})
    if "error" in url:
        raise SystemExit("sign-in refused")
    return op


def launch(code, overrides):
    op = login()
    _, page = get(op, "/use-cases/" + code)
    parser = Inputs()
    parser.feed(page)
    form = dict(parser.fields)
    form.update(overrides)
    form.setdefault("kind", "DEMO")
    url, _ = post(op, "/use-cases/" + code, form)
    run_id = re.search(r"/s/([^/]+)/preview", url).group(1)
    _, preview = get(op, f"/s/{run_id}/preview")
    post(op, f"/s/{run_id}/provision", {"_csrf": csrf(preview)})
    print(run_id)


def state(run_id):
    op = login()
    _, body = get(op, f"/s/{run_id}/state?from=0&pane=x")
    data = json.loads(body)
    return data


def wait(run_id, timeout=1800):
    deadline = time.time() + timeout
    last = None
    while time.time() < deadline:
        data = state(run_id)
        steps = [(s.get("id"), s.get("state")) for s in data.get("steps", [])]
        summary = (data["state"], data.get("slowWorkPending"), tuple(steps))
        if summary != last:
            print(json.dumps({"state": data["state"], "slow": data.get("slowWorkPending"), "steps": steps}), flush=True)
            last = summary
        if any(s == "FAILED" for _, s in steps):
            log = "\n".join(l.get("text", str(l)) if isinstance(l, dict) else str(l) for l in data.get("log", [])[-40:])
            raise SystemExit("a step failed:\n" + log)
        if data["state"] == "FAILED":
            raise SystemExit("run failed")
        if data["state"] == "SUCCEEDED" and not data.get("slowWorkPending"):
            return
        time.sleep(15)
    raise SystemExit("timed out waiting for provisioning")


def destroy(run_id):
    op = login()
    _, page = get(op, f"/s/{run_id}")
    post(op, f"/s/{run_id}/destroy", {"_csrf": csrf(page)})
    print("destroy requested for", run_id)


if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "launch":
        launch(sys.argv[2], dict(kv.split("=", 1) for kv in sys.argv[3:]))
    elif cmd == "state":
        print(json.dumps(state(sys.argv[2]), indent=1)[:4000])
    elif cmd == "wait":
        wait(sys.argv[2])
    elif cmd == "destroy":
        destroy(sys.argv[2])
    else:
        raise SystemExit("usage: cna_session.py launch CODE [K=V...] | state ID | wait ID | destroy ID")
