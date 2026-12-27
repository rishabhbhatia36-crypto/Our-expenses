"""A pretend Supabase with made-up expenses, for the automated tests on simulated iPhones.
It behaves like the real server software; tools/test-server.sh runs the same checks against that.
Usage: python3 ios/tools/fake-server.py [port]
"""
import datetime, json, sys, threading, time, uuid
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
        today = datetime.date.today()
        notes = {"Groceries": "Weekly shop", "Eating out": "Dinner", "Travel": "Flights", "Subscriptions": "Music"}
        for i in range(2500 if big else 150):
            c = ["Groceries", "Eating out", "Transport", "Groceries", "Shopping", "Subscriptions", "Eating out", "Health & wellbeing", "Travel", "Baby"][i % 10]
            who = ["a", "b", "ab", "a", "b"][i % 5]
            # the first 40 fall inside this month, whatever the date is
            d = today.replace(day=1 + i * 7 % today.day) if i < 40 else today - datetime.timedelta(days=(i * 5) % 330 + 31)
            self.rows[f"s{i}"] = {"id": f"s{i}", "amt": round(20 + (i * 37 % 190) + (i % 4) * .25, 2), "cat": c, "date": str(d), "note": notes.get(c, "") if i % 3 else "", "who": who,
                                  "sa": .5 if who == "ab" else None, "by_email": "sam@example.com", "at": 1700000000000 + i}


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
                if t == "settings": return self.reply(200, [{"data": db.settings}])
                rows = sorted(db.rows.values(), key=lambda r: (r["date"], r["id"]), reverse=True); o = int(q["offset"])
                return self.reply(200, rows[o:o + min(1000, int(q["limit"]))])
            if not member: return self.reply(403, {"message": "new row violates row-level security policy"})
            if self.command == "DELETE": db.rows.pop(q["id"].removeprefix("eq."), None); return self.reply(204)
            if t == "settings": db.settings = body["data"]; return self.reply(201)
            if set(body) != COLS: return self.reply(400, {"message": "wrong columns"})
            if not 0 < body["amt"] < 1e10: return self.reply(400, {"message": "numeric field overflow"})
            db.rows[body["id"]] = body
            self.reply(201)

    do_GET = do_POST = do_PUT = do_DELETE = handle_any


ThreadingHTTPServer.daemon_threads = True
ThreadingHTTPServer(("0.0.0.0", next((int(a) for a in sys.argv[1:] if a.isdigit()), 54999)), H).serve_forever()
