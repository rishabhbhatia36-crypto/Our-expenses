"""A pretend Supabase with made-up expenses, for the automated tests on simulated iPhones.
It behaves like the real server software; tools/test-server.sh runs the same checks against that.
Usage: python3 ios/tools/fake-server.py [port]
"""
import calendar, datetime, json, sys, threading, time, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

LOCK = threading.RLock()
CATS = ["Groceries", "Eating out", "Drinking out", "Layover", "Shopping", "Clothes", "Subscriptions", "Telecom", "Health & wellbeing", "Transport", "Travel", "Gifts", "Baby", "Charlie", "Other bills"]
COLS = {"id", "amt", "cat", "date", "note", "who", "sa", "by_email", "at"}


class DB:
    def __init__(self, big):
        self.users = {"sam@example.com": "test-password-1", "alex@example.com": "test-password-2", "stranger@example.com": "test-password-3"}
        self.members = [{"email": "sam@example.com", "person": "a"}, {"email": "alex@example.com", "person": "b"}]
        self.access, self.refresh, self.offline = {}, {}, False
        self.settings = {"currency": "AED", "cats": CATS, "catv": 2, "names": {"a": "Sam", "b": "Alex"}, "income": 30000, "allow": {"a": 5000, "b": 3000}, "bud": {"a": {"Groceries": 900}, "b": {"Shopping": 300}}}
        self.rows = {}
        self.rules = {}
        self.add_rule({"id": "rent", "amt": 4500, "cat": "Other bills", "note": "Rent", "who": "a", "sa": None, "start": str(datetime.date.today() + datetime.timedelta(days=9)), "unit": "month", "every": 1, "done": 0, "by_email": None})
        today = datetime.date.today()
        notes = {"Groceries": "Weekly shop", "Eating out": "Dinner", "Travel": "Flights", "Subscriptions": "Music"}
        for i in range(2500 if big else 150):
            c = ["Groceries", "Eating out", "Transport", "Groceries", "Shopping", "Subscriptions", "Eating out", "Health & wellbeing", "Travel", "Baby"][i % 10]
            who = ["a", "b", "ab", "a", "b"][i % 5]
            # the first 40 fall inside this month, whatever the date is
            d = today.replace(day=1 + i * 7 % today.day) if i < 40 else today - datetime.timedelta(days=(i * 5) % 330 + 31)
            self.rows[f"s{i}"] = {"id": f"s{i}", "amt": round(20 + (i * 37 % 190) + (i % 4) * .25, 2), "cat": c, "date": str(d), "note": notes.get(c, "") if i % 3 else "", "who": who,
                                  "sa": .5 if who == "ab" else None, "by_email": "sam@example.com", "at": 1700000000000 + i}

    def add_rule(self, r):
        self.rules[r["id"]] = r
        r["next"] = occurrence(r, r["done"])

    def add_due(self, today):
        n = 0
        for r in self.rules.values():
            while r["next"] <= today:
                i = f"r_{r['id']}_{r['next']}"
                if i not in self.rows:
                    self.rows[i] = {"id": i, "date": r["next"], "at": int(time.time() * 1000), **{k: r[k] for k in ("amt", "cat", "note", "who", "sa", "by_email")}}; n += 1
                r["done"] += 1; r["next"] = occurrence(r, r["done"])
        return n


def occurrence(r, n):
    s = datetime.date.fromisoformat(r["start"])
    if r["unit"] == "week": return str(s + datetime.timedelta(days=7 * r["every"] * n))
    y, m = divmod(s.year * 12 + s.month - 1 + r["every"] * n * (12 if r["unit"] == "year" else 1), 12)
    return str(datetime.date(y, m + 1, min(s.day, calendar.monthrange(y, m + 1)[1])))


db = DB("--big" in sys.argv)


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass

    def reply(self, code, body=None):
        d = b"" if body is None else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(d)))
        self.end_headers(); self.wfile.write(d)

    def tokens(self, email):
        a, r = uuid.uuid4().hex, uuid.uuid4().hex
        db.access[a] = db.refresh[r] = email
        self.reply(200, {"access_token": a, "refresh_token": r, "expires_in": 3600, "token_type": "bearer", "user": {"email": email}})

    def handle_any(self):
        global db
        u = urlsplit(self.path); q = {k: v[0] for k, v in parse_qs(u.query).items()}
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0)); body = json.loads(raw) if raw else {}
        with LOCK:
            if u.path == "/test/reset": db = DB("--big" in sys.argv); return self.reply(200)
            if u.path == "/test/offline": db.offline = q["on"] == "1"; return self.reply(200)
            if u.path == "/test/expense": db.rows[body["id"]] = body; return self.reply(200)
            if u.path == "/test/rows": return self.reply(200, list(db.rows.values()))
            if db.offline: return self.reply(503, {"message": "asleep"})
            if not self.headers.get("apikey"): return self.reply(401, {"message": "No API key found in request"})
            if u.path == "/auth/v1/token":
                if q["grant_type"] == "password":
                    e = body["email"].lower()
                    return self.tokens(e) if db.users.get(e) == body["password"] else self.reply(400, {"error_code": "invalid_credentials", "msg": "Invalid login credentials"})
                e = db.refresh.pop(body["refresh_token"], None)
                return self.tokens(e) if e else self.reply(400, {"error_code": "refresh_token_not_found", "msg": "Invalid Refresh Token"})
            email = db.access.get((self.headers.get("Authorization") or "")[7:])
            if u.path == "/auth/v1/logout": return self.reply(204)
            if not email: return self.reply(401, {"code": "PGRST301", "message": "JWT expired"})
            if u.path == "/auth/v1/user":
                if len(body["password"]) < 6: return self.reply(422, {"msg": "Password should be at least 6 characters."})
                db.users[email] = body["password"]; return self.reply(200, {"email": email})
            member = any(m["email"] == email for m in db.members); t = u.path.rsplit("/", 1)[-1]
            if self.command == "GET":
                if not member: return self.reply(200, [])
                if t == "members": return self.reply(200, db.members)
                if t == "recurring": return self.reply(200, sorted(db.rules.values(), key=lambda r: (r["next"], r["id"])))
                if t == "settings": return self.reply(200, [{"data": db.settings}])
                rows = sorted(db.rows.values(), key=lambda r: (r["date"], r["id"]), reverse=True); o = int(q["offset"])
                return self.reply(200, rows[o:o + min(1000, int(q["limit"]))])
            if not member: return self.reply(403, {"message": "new row violates row-level security policy"})
            if t == "post_recurring": return self.reply(200, db.add_due(body["p_today"]))
            if t == "recurring":
                i = q.get("id", "").removeprefix("eq.")
                if "next" in body: return self.reply(400, {"message": "cannot insert a non-DEFAULT value into column \"next\""})
                if self.command == "DELETE": db.rules.pop(i, None); return self.reply(204)
                if self.command == "PATCH":
                    if i not in db.rules: return self.reply(200, [])
                    db.add_rule({**db.rules[i], **body}); return self.reply(200, [{"id": i}])
                db.add_rule(body); return self.reply(201)
            if self.command == "DELETE": db.rows.pop(q["id"].removeprefix("eq."), None); return self.reply(204)
            if t == "settings": db.settings = body["data"]; return self.reply(201)
            if set(body) != COLS: return self.reply(400, {"message": "wrong columns"})
            if not 0 < body["amt"] < 1e10: return self.reply(400, {"message": "numeric field overflow"})
            db.rows[body["id"]] = body
            self.reply(201)

    do_GET = do_POST = do_PATCH = do_PUT = do_DELETE = handle_any


ThreadingHTTPServer.daemon_threads = True
ThreadingHTTPServer(("0.0.0.0", next((int(a) for a in sys.argv[1:] if a.isdigit()), 54999)), H).serve_forever()
