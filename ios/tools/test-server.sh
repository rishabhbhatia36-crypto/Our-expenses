#!/bin/sh
# Starts a throwaway copy of the server software the app talks to: Postgres, PostgREST and Supabase's login service.
# It never touches the real database. Then:
#   docker run --rm --network exp-net -e TEST_SERVER=http://exp-gate -e TEST_KEY=$(cat /tmp/exp-key) -v $PWD/ios/Core:/w -w /w swift:6.1 swift test
set -e
cd "$(dirname "$0")/../.."
S=throwaway-secret-for-local-tests-only-0123456789
for c in exp-gate exp-rest exp-auth exp-db; do docker rm -f $c >/dev/null 2>&1 || true; done
docker network create exp-net >/dev/null 2>&1 || true
docker run -d --name exp-db --network exp-net -e POSTGRES_PASSWORD=pg postgres:16-alpine -c wal_level=logical >/dev/null
until docker exec exp-db psql -U postgres -h 127.0.0.1 -c 'select 1' >/dev/null 2>&1; do sleep 1; done
docker exec -i exp-db psql -q -v ON_ERROR_STOP=1 -U postgres <<'SQL'
create role anon nologin; create role authenticated nologin; create role service_role nologin bypassrls;
create role authenticator login noinherit password 'pg'; grant anon, authenticated, service_role to authenticator;
create role supabase_auth_admin login createrole noinherit password 'pg'; create schema auth authorization supabase_auth_admin;
alter role supabase_auth_admin set search_path = auth;
grant usage on schema public, auth to anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
SQL
docker run -d --name exp-auth --network exp-net -e GOTRUE_API_HOST=0.0.0.0 -e PORT=9999 -e API_EXTERNAL_URL=http://exp-gate -e GOTRUE_DB_DRIVER=postgres \
  -e DATABASE_URL="postgres://supabase_auth_admin:pg@exp-db:5432/postgres" -e GOTRUE_SITE_URL=http://exp-gate -e GOTRUE_JWT_SECRET=$S -e GOTRUE_JWT_EXP=3600 \
  -e GOTRUE_JWT_AUD=authenticated -e GOTRUE_JWT_DEFAULT_GROUP_NAME=authenticated -e GOTRUE_MAILER_AUTOCONFIRM=true -e GOTRUE_EXTERNAL_EMAIL_ENABLED=true \
  -e GOTRUE_SECURITY_REFRESH_TOKEN_ROTATION_ENABLED=true -e GOTRUE_SECURITY_REFRESH_TOKEN_REUSE_INTERVAL=0 supabase/gotrue:v2.189.0 >/dev/null
until docker exec exp-db psql -U postgres -tc "select 1 from pg_proc p join pg_namespace n on n.oid=pronamespace where nspname='auth' and proname='jwt'" | grep -q 1; do sleep 1; done
sleep 1
docker exec -i exp-db psql -q -v ON_ERROR_STOP=1 -U postgres < schema.sql
docker exec -i exp-db psql -q -v ON_ERROR_STOP=1 -U postgres <<'SQL'
insert into members values ('sam@example.com','a'),('alex@example.com','b');
insert into settings values ('main','{"currency":"AED","cats":["Groceries","Eating out","Gifts"],"catv":2,"names":{"a":"Sam","b":"Alex"}}');
insert into expenses(id,amt,cat,date,who) select 'seed'||g, 1+g%50, 'Groceries', date '2026-12-20' - g%30, case g%2 when 0 then 'a' else 'b' end from generate_series(1,2500) g;
SQL
docker run -d --name exp-rest --network exp-net -e PGRST_DB_URI="postgres://authenticator:pg@exp-db:5432/postgres" -e PGRST_DB_SCHEMAS=public \
  -e PGRST_DB_ANON_ROLE=anon -e PGRST_JWT_SECRET=$S -e PGRST_DB_MAX_ROWS=1000 postgrest/postgrest >/dev/null
cat > /tmp/exp-gate.conf <<'N'
server { listen 80; resolver 127.0.0.11;
  location /auth/v1/ { proxy_pass http://exp-auth:9999/; }
  location /rest/v1/ { proxy_pass http://exp-rest:3000/; } }
N
docker run -d --name exp-gate --network exp-net -p 54321:80 -v /tmp/exp-gate.conf:/etc/nginx/conf.d/default.conf:ro nginx:alpine >/dev/null
python3 - "$S" > /tmp/exp-key <<'P'
import base64,hashlib,hmac,json,sys
e=lambda b:base64.urlsafe_b64encode(b).rstrip(b'=').decode()
m=e(b'{"alg":"HS256","typ":"JWT"}')+'.'+e(json.dumps({"role":"anon","iss":"supabase","exp":4102444800}).encode())
print(m+'.'+e(hmac.new(sys.argv[1].encode(),m.encode(),hashlib.sha256).digest()),end='')
P
for u in sam:1 alex:2 stranger:3; do
  curl -sf --noproxy localhost --retry 10 --retry-all-errors -o /dev/null -H "apikey: $(cat /tmp/exp-key)" -H 'Content-Type: application/json' \
    -d "{\"email\":\"${u%:*}@example.com\",\"password\":\"test-password-${u#*:}\"}" http://localhost:54321/auth/v1/signup
done
echo ready
