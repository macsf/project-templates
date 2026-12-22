#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMPLATES_DIR="$SCRIPT_DIR/templates"
WORKFLOWS_ROOT="$SCRIPT_DIR/workflow-templates/templates"

# ── Colors ──────────────────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
RESET='\033[0m'

# Labels of the self-hosted runner (see the github-runner.sh setup)
SELF_HOSTED_RUNS_ON="[self-hosted, linux, x64, homelab]"

# ── Helpers ──────────────────────────────────────────────────────────────────

info()    { echo -e "${CYAN}[info]${RESET} $*"; }
success() { echo -e "${GREEN}[done]${RESET} $*"; }
warn()    { echo -e "${YELLOW}[warn]${RESET} $*"; }
error()   { echo -e "${RED}[error]${RESET} $*" >&2; exit 1; }

prompt() {
  local var_name="$1"
  local message="$2"
  local default="${3:-}"
  local value=""

  if [[ -n "$default" ]]; then
    read -r -p "$(echo -e "${BOLD}${message}${RESET} [${default}]: ")" value
    value="${value:-$default}"
  else
    while [[ -z "$value" ]]; do
      read -r -p "$(echo -e "${BOLD}${message}${RESET}: ")" value
    done
  fi

  printf -v "$var_name" '%s' "$value"
}

# Render template vars in all files in a directory (recursive)
render() {
  local dir="$1"
  shift
  local find_args=("-type" "f")

  local sed_expr=""
  while [[ $# -ge 2 ]]; do
    local key="$1"
    local val="$2"
    shift 2
    local escaped_val
    escaped_val=$(printf '%s' "$val" | sed 's|/|\\/|g; s|&|\\&|g')
    sed_expr="${sed_expr}s|${key}|${escaped_val}|g;"
  done

  find "$dir" "${find_args[@]}" | while IFS= read -r file; do
    case "$file" in
      *.png|*.jpg|*.jpeg|*.gif|*.webp|*.ico|*.woff|*.woff2|*.ttf|*.eot|*.zip|*.gz|*.bin)
        continue ;;
    esac
    sed -i.bak "$sed_expr" "$file"
    rm -f "${file}.bak"
  done
}

copy_rendered() {
  local src="$1"
  local dest="$2"
  mkdir -p "$(dirname "$dest")"
  cp "$src" "$dest"
  echo "  wrote $dest"
}

usage() {
  cat <<'EOF'
Usage: scaffold.sh [TARGET_DIR] [options]

Options:
  --template vite|nextjs|cli
  --name NAME                 kebab-case, min 3 chars
  --title TITLE
  --pnpm VERSION              default 10
  --node VERSION              default 24
  --db sqlite|postgres|mysql  sqlite is nextjs only (default: postgres for vite, sqlite for nextjs)
  --db-layer prisma|pg        vite with PostgreSQL only: Prisma (default) or raw pg with SQL migrations
  --database-url URL
  --tunnel / --no-tunnel      develop against a PostgreSQL or MySQL database behind a Cloudflare Access tunnel
  --tunnel-hostname HOST      Cloudflare Access hostname of the database (implies --tunnel)
  --tunnel-port N             local port for the tunnel (default 5432)
  --app-port N
  --api-port N                vite only
  --versioning semver|build   semver (default) or build number `Build n - YYMMDDhhmm`
  --deploy hostinger|docker-compose|none  production provider
  --staging hostinger|docker-compose|none staging provider (default: docker-compose when production is enabled)
  Both provider flags also accept coolify for manually configured Compose deployments.
  --ci / --no-ci
  --runner github|self-hosted GitHub Actions runner (default github)
  --bump / --no-bump          pnpm update --latest
  --yes, -y                   no prompts; missing values use defaults
  --help, -h

Examples:
  bash scaffold.sh ~/projects/my-app
  bash scaffold.sh ~/projects/my-cli --template cli --name my-cli --yes
EOF
}

# If FLAG_VAL is set, use it. If YES, use DEFAULT (error if empty). Else prompt.
apply_or_prompt() {
  local var_name="$1"
  local message="$2"
  local default="${3:-}"
  local flag_val="${4:-}"

  if [[ -n "$flag_val" ]]; then
    printf -v "$var_name" '%s' "$flag_val"
    return
  fi
  if [[ "$YES" -eq 1 ]]; then
    [[ -n "$default" ]] || error "$message is required (pass a flag or omit --yes)"
    printf -v "$var_name" '%s' "$default"
    return
  fi
  prompt "$var_name" "$message" "$default"
}

apply_yn() {
  local var_name="$1"
  local message="$2"
  local default="$3"
  local flag_val="${4:-}"
  local value=""

  if [[ -n "$flag_val" ]]; then
    printf -v "$var_name" '%s' "$flag_val"
    return
  fi
  if [[ "$YES" -eq 1 ]]; then
    printf -v "$var_name" '%s' "$default"
    return
  fi
  read -r -p "$(echo -e "${BOLD}${message}${RESET} [${default}]: ")" value
  printf -v "$var_name" '%s' "${value:-$default}"
}

# Show what a question decides before it is asked. Silent with --yes or when a flag already answers it.
# $1 = flag value, $2 = one plain sentence on what it decides, $3.. = one line per option, default, later cost.
explain() {
  local flag="$1"
  shift
  [[ "$YES" -eq 0 && -z "$flag" ]] || return 0
  local line
  echo ""
  echo -e "${BOLD}$1${RESET}"
  shift
  for line in "$@"; do
    echo "  $line"
  done
}

# Answers go to AGENTS.md so a later agent does not re-ask or assume.
DECISIONS=()

# $1 = question, $2 = answer, $3 = why this answer and what it means, $4 = what changes if it is switched later
record_decision() {
  DECISIONS+=("- **$1**: $2. $3 Switching later: $4")
}

# Append the recorded answers to the scaffolded project's AGENTS.md.
write_decisions() {
  local file="$1/AGENTS.md" entry
  [[ -f "$file" && ${#DECISIONS[@]} -gt 0 ]] || return 0
  {
    echo ""
    echo "## Setup decisions"
    echo ""
    echo "Chosen when this project was scaffolded. Do not re-ask or assume otherwise; changing one is a deliberate change."
    echo ""
    for entry in "${DECISIONS[@]}"; do
      echo "$entry"
    done
  } >> "$file"
  echo "  wrote $file (setup decisions)"
}

require_flag_value() {
  [[ $# -ge 2 ]] || error "$1 requires a value"
}

resolve_template() {
  case "$1" in
    1|vite) TEMPLATE="vite" ;;
    2|nextjs) TEMPLATE="nextjs" ;;
    3|cli) TEMPLATE="cli" ;;
    *) error "Invalid template: $1 (vite, nextjs, or cli)" ;;
  esac
}

resolve_deploy() {
  case "$1" in
    1|hostinger)
      DEPLOY_SCHEME="hostinger"
      DEPLOY_SCHEME_LABEL="Hostinger"
      WORKFLOW_TIER="docker-hostinger"
      ;;
    2|docker|docker-compose|dokploy|coolify)
      DEPLOY_SCHEME="docker-compose"
      DEPLOY_SCHEME_LABEL="Dokploy"
      [[ "$1" == "coolify" ]] && DEPLOY_SCHEME_LABEL="Coolify"
      WORKFLOW_TIER="docker-compose"
      ;;
    3|none|ci)
      DEPLOY_SCHEME="none"
      DEPLOY_SCHEME_LABEL="CI only"
      WORKFLOW_TIER="library"
      ;;
    *) error "Invalid deploy scheme: $1 (hostinger, docker-compose, or none)" ;;
  esac
}

resolve_runner() {
  case "$1" in
    1|github|github-hosted) RUNNER="github"; RUNNER_LABEL="GitHub-hosted" ;;
    2|self-hosted|local)    RUNNER="self-hosted"; RUNNER_LABEL="Self-hosted (homelab)" ;;
    *) error "Invalid runner: $1 (github or self-hosted)" ;;
  esac
}

# Point the copied workflows at the self-hosted runner.
# The machine's own services share localhost, so fixed service ports and the
# gha buildx cache are replaced (layer cache persists on the runner), and the
# setup-node pnpm cache gives way to a persistent pnpm store on the runner.
convert_to_self_hosted() {
  local wf_dir="$1"
  local file
  for file in "$wf_dir"/*.yml; do
    [[ -f "$file" ]] || continue
    sed -i.bak -E \
      -e "s|^([[:space:]]*runs-on:[[:space:]]*)ubuntu-[a-z0-9.]+[[:space:]]*$|\1${SELF_HOSTED_RUNS_ON}|" \
      -e 's|^([[:space:]]*- )5432:5432[[:space:]]*$|\15432|' \
      -e "s|127\\.0\\.0\\.1:5432/|127.0.0.1:\${{ job.services.postgres.ports['5432'] }}/|" \
      -e '/uses: docker\/setup-buildx-action/d' \
      -e '/^[[:space:]]*cache-(from|to): type=gha/d' \
      -e '/^[[:space:]]*cache: pnpm[[:space:]]*$/d' \
      -e 's|^([[:space:]]*)- run: pnpm install --frozen-lockfile[[:space:]]*$|\1# The runner keeps its disk between runs: a fixed store beats the GitHub-hosted cache.\
\1- name: Use a persistent pnpm store\
\1  run: echo "pnpm_config_store_dir=$HOME/.pnpm-store" >> "$GITHUB_ENV"\
\
\1- run: pnpm install --frozen-lockfile|' \
      "$file"
    rm -f "${file}.bak"
    echo "  converted $file"
  done
}

resolve_db() {
  case "$1" in
    sqlite)
      DB_PROVIDER="sqlite"
      DB_LABEL="SQLite"
      DB_URL_SCHEME="file"
      DB_PORT=""
      DATABASE_URL="file:./dev.db"
      DB_BUILD_URL="file:./dev.db"
      ;;
    postgres|postgresql)
      DB_PROVIDER="postgresql"
      DB_LABEL="PostgreSQL"
      DB_URL_SCHEME="postgresql"
      DB_PORT="5432"
      DATABASE_URL="postgresql://postgres:password@127.0.0.1:5432/${PROJECT_NAME}"
      DB_BUILD_URL="postgresql://build:build@127.0.0.1:5432/build"
      ;;
    mysql)
      DB_PROVIDER="mysql"
      DB_LABEL="MySQL"
      DB_URL_SCHEME="mysql"
      DB_PORT="3306"
      DATABASE_URL="mysql://root:password@127.0.0.1:3306/${PROJECT_NAME}"
      DB_BUILD_URL="mysql://build:build@127.0.0.1:3306/build"
      ;;
    *) error "Invalid database: $1 (sqlite, postgres or mysql)" ;;
  esac
}

# ── Option cleanup helpers ────────────────────────────────────────────────────

# A Cloudflare Access hostname: dotted, no scheme, no path, no spaces. Rejects SSH aliases.
valid_tunnel_hostname() {
  [[ "$1" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$ ]]
}

valid_port() {
  [[ "$1" =~ ^[0-9]+$ ]] && (( $1 >= 1 && $1 <= 65535 ))
}

gen_secret() {
  node -p "require('node:crypto').randomBytes(32).toString('hex')"
}

# Set KEY=<value> on the first line of a dotenv file that is exactly KEY= (blank value).
fill_blank_secret() {
  local file="$1" key="$2" value
  grep -q "^${key}=\$" "$file" || return 0
  value="$(gen_secret)"
  sed -i.bak "s|^${key}=\$|${key}=${value}|" "$file"
  rm -f "${file}.bak"
}

# Keep or drop blocks marked with `@if <feature>` ... `@endif` (comment prefix #, // or <!-- -->).
# `@if !<feature>` keeps the block when the feature is off. Marker lines are always removed.
# $2.. = enabled features.
strip_blocks() {
  local dir="$1"
  shift
  local feats=" $* "
  local file tmp
  while IFS= read -r file; do
    tmp="${file}.strip"
    awk -v feats="$feats" '
      function active(  i) { for (i = 1; i <= depth; i++) if (!ok[i]) return 0; return 1 }
      {
        if (match($0, /^[[:space:]]*(#|\/\/|<!--)[[:space:]]*@if[[:space:]]+!?[a-z0-9-]+/)) {
          name = substr($0, RSTART, RLENGTH)
          sub(/^.*@if[[:space:]]+/, "", name)
          neg = (substr(name, 1, 1) == "!")
          if (neg) name = substr(name, 2)
          on = index(feats, " " name " ") > 0
          depth++
          ok[depth] = neg ? !on : on
          next
        }
        if ($0 ~ /^[[:space:]]*(#|\/\/|<!--)[[:space:]]*@endif/) { depth--; next }
        if (active()) print
      }
    ' "$file" > "$tmp"
    cat "$tmp" > "$file"
    rm -f "$tmp"
  done < <(grep -rlE '(#|//|<!--)[[:space:]]*@if[[:space:]]' "$dir" \
    --exclude-dir=node_modules --exclude-dir=.git --exclude=pnpm-lock.yaml 2>/dev/null || true)
}

# Edit package.json with a small node program (JSON has no comments, so no marker blocks).
# $1 = target dir, $2 = JS body that mutates `p`.
edit_package_json() {
  local dir="$1" body="$2"
  node -e '
    const fs = require("node:fs");
    const file = process.argv[1] + "/package.json";
    const p = JSON.parse(fs.readFileSync(file, "utf8"));
    '"$body"'
    fs.writeFileSync(file, JSON.stringify(p, null, 2) + "\n");
  ' "$dir"
}

# Fail when the scaffold left references to options the user did not choose.
check_leftovers() {
  local dir="$1" problems=0 hits
  report() {
    hits="$(grep -rniE "$2" "$dir" --exclude-dir=node_modules --exclude-dir=.git \
      --exclude=pnpm-lock.yaml --exclude-dir=.github 2>/dev/null || true)"
    if [[ -n "$hits" ]]; then
      echo -e "${RED}[leftover]${RESET} $1:" >&2
      echo "$hits" | head -20 >&2
      problems=1
    fi
  }
  report "unrendered template variables" '(^|[^$])\{\{[A-Z_]+\}\}'
  [[ "$USE_HOSTINGER" == "1" ]] || report "Hostinger references" 'hostinger'
  [[ "$USE_DOKPLOY" == "1" ]] || report "Dokploy references" 'dokploy'
  [[ "$DEPLOY_SCHEME" != "none" ]] || report "Docker references" 'docker-compose|docker compose|Dockerfile|DOCKER\.md|docker/entrypoint|host\.docker\.internal'
  [[ "$USE_TUNNEL" == "1" ]] || report "tunnel references" 'tunnel|cloudflared|CF_ACCESS'
  [[ "$DB_PROVIDER" == "sqlite" ]] || report "SQLite references" 'sqlite'
  [[ "$DB_PROVIDER" == "postgresql" ]] || report "PostgreSQL references" 'postgres|adapter-pg|pg_hba'
  [[ "$DB_PROVIDER" == "mysql" ]] || report "MySQL references" 'mysql|mariadb'
  [[ "$DB_LAYER" != "pg" ]] || report "Prisma references" 'prisma'
  [[ "$DB_LAYER" == "pg" ]] || report "raw pg references" 'db/migrations|schema_migrations|db-migrate|db:migrate:(down|status)'
  return "$problems"
}

# Full pnpm version for the packageManager field (corepack and pnpm/action-setup need x.y.z).
resolve_pnpm_full() {
  local want="$1" local_v found
  if [[ "$want" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then echo "$want"; return 0; fi
  local_v="$(pnpm --version 2>/dev/null || true)"
  if [[ "$local_v" == "${want}."* ]]; then echo "$local_v"; return 0; fi
  found="$(npm view "pnpm@${want}" version 2>/dev/null | tail -1 | awk '{print $NF}' | tr -d "'" || true)"
  [[ "$found" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
  echo "$found"
}

# ── Validate tools ────────────────────────────────────────────────────────────

for cmd in git pnpm node sed find cp awk grep; do
  command -v "$cmd" >/dev/null 2>&1 || error "'$cmd' is required but not installed."
done

# ── Flags ─────────────────────────────────────────────────────────────────────

YES=0
FLAG_TEMPLATE=""
FLAG_NAME=""
FLAG_TITLE=""
FLAG_PNPM=""
FLAG_NODE=""
FLAG_DB=""
FLAG_DB_LAYER=""
FLAG_DATABASE_URL=""
FLAG_TUNNEL=""
FLAG_TUNNEL_HOSTNAME=""
FLAG_TUNNEL_PORT=""
FLAG_APP_PORT=""
FLAG_API_PORT=""
FLAG_DEPLOY=""
FLAG_STAGING=""
FLAG_VERSIONING=""
FLAG_CI=""
FLAG_RUNNER=""
FLAG_BUMP=""
TARGET_DIR=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --template)      require_flag_value "$@"; FLAG_TEMPLATE="$2"; shift 2 ;;
    --name)          require_flag_value "$@"; FLAG_NAME="$2"; shift 2 ;;
    --title)         require_flag_value "$@"; FLAG_TITLE="$2"; shift 2 ;;
    --pnpm)          require_flag_value "$@"; FLAG_PNPM="$2"; shift 2 ;;
    --node)          require_flag_value "$@"; FLAG_NODE="$2"; shift 2 ;;
    --db)            require_flag_value "$@"; FLAG_DB="$2"; shift 2 ;;
    --db-layer)      require_flag_value "$@"; FLAG_DB_LAYER="$2"; shift 2 ;;
    --database-url)  require_flag_value "$@"; FLAG_DATABASE_URL="$2"; shift 2 ;;
    --tunnel)        FLAG_TUNNEL="Y"; shift ;;
    --no-tunnel)     FLAG_TUNNEL="n"; shift ;;
    --tunnel-hostname) require_flag_value "$@"; FLAG_TUNNEL_HOSTNAME="$2"; FLAG_TUNNEL="Y"; shift 2 ;;
    --tunnel-port)   require_flag_value "$@"; FLAG_TUNNEL_PORT="$2"; shift 2 ;;
    --app-port)      require_flag_value "$@"; FLAG_APP_PORT="$2"; shift 2 ;;
    --api-port)      require_flag_value "$@"; FLAG_API_PORT="$2"; shift 2 ;;
    --deploy)        require_flag_value "$@"; FLAG_DEPLOY="$2"; shift 2 ;;
    --staging)       require_flag_value "$@"; FLAG_STAGING="$2"; shift 2 ;;
--versioning)    require_flag_value "$@"; FLAG_VERSIONING="$2"; shift 2 ;;
    --ci)            FLAG_CI="Y"; shift ;;
    --no-ci)         FLAG_CI="n"; shift ;;
    --runner)        require_flag_value "$@"; FLAG_RUNNER="$2"; shift 2 ;;
    --bump)          FLAG_BUMP="Y"; shift ;;
    --no-bump)       FLAG_BUMP="n"; shift ;;
    --yes|-y)        YES=1; shift ;;
    --help|-h)       usage; exit 0 ;;
    -*)              error "Unknown flag: $1" ;;
    *)
      if [[ -z "$TARGET_DIR" ]]; then
        TARGET_DIR="$1"
        shift
      else
        error "Unexpected argument: $1"
      fi
      ;;
  esac
done

# ── Banner ────────────────────────────────────────────────────────────────────

echo ""
echo -e "${BOLD}╔══════════════════════════════════════╗${RESET}"
echo -e "${BOLD}║       Project Template Scaffold       ║${RESET}"
echo -e "${BOLD}╚══════════════════════════════════════╝${RESET}"
echo ""

# ── Prompts ───────────────────────────────────────────────────────────────────

if [[ -z "$TARGET_DIR" ]]; then
  [[ "$YES" -eq 1 ]] && error "Pass a target directory with --yes"
  prompt TARGET_DIR "Target directory (absolute or relative path)"
fi
if [[ "$TARGET_DIR" != /* ]]; then
  TARGET_DIR="$PWD/$TARGET_DIR"
fi
TARGET_DIR="$(cd "$(dirname "$TARGET_DIR")" 2>/dev/null && pwd)/$(basename "$TARGET_DIR")"

if [[ -e "$TARGET_DIR" ]]; then
  error "Directory already exists: $TARGET_DIR"
fi

if [[ -n "$FLAG_NAME" ]]; then
  PROJECT_NAME="$FLAG_NAME"
elif [[ "$YES" -eq 1 ]]; then
  PROJECT_NAME="$(basename "$TARGET_DIR")"
else
  prompt PROJECT_NAME "Project name (kebab-case, min 3 chars)"
fi
if ! [[ "$PROJECT_NAME" =~ ^[a-z][a-z0-9-]*$ ]]; then
  error "Project name must be kebab-case (lowercase letters, numbers, hyphens)"
fi
if [[ ${#PROJECT_NAME} -lt 3 ]]; then
  error "Project name must be at least 3 characters (Hostinger rejects shorter names)"
fi

DERIVED_TITLE=$(echo "$PROJECT_NAME" | sed 's/-/ /g' | awk '{for(i=1;i<=NF;i++) $i=toupper(substr($i,1,1)) substr($i,2); print}')
apply_or_prompt PROJECT_TITLE "Project title" "$DERIVED_TITLE" "$FLAG_TITLE"

if [[ -n "$FLAG_TEMPLATE" ]]; then
  resolve_template "$FLAG_TEMPLATE"
elif [[ "$YES" -eq 1 ]]; then
  error "Pass --template vite|nextjs|cli with --yes"
else
  explain "" "Template: the code base this project starts from." \
    "1) vite: React SPA (Vite) plus a separate Express API. Two processes in dev, one image in production." \
    "2) nextjs: Next.js App Router with NextAuth. One process, server components." \
    "3) cli: TypeScript command-line tool. No Docker, no database, no env files." \
    "Default: 1 (vite), the most exercised template." \
    "Switching later: not possible in place. The folder layout, auth and build differ, so it means a rewrite."
  prompt TEMPLATE_CHOICE "Template (1 vite, 2 nextjs, 3 cli)" "1"
  resolve_template "$TEMPLATE_CHOICE"
fi
case "$TEMPLATE" in
  vite)   record_decision "Template" "vite (React + Vite + Express)" "Separate SPA and API." "a rewrite; layout, auth and build differ." ;;
  nextjs) record_decision "Template" "nextjs (App Router + NextAuth)" "One process with server components." "a rewrite; layout, auth and build differ." ;;
  cli)    record_decision "Template" "cli (TypeScript ESM command-line tool)" "No server, database or Docker." "a rewrite; web templates have nothing in common with it." ;;
esac

echo ""
apply_or_prompt PNPM_VERSION "pnpm version" "10" "$FLAG_PNPM"
apply_or_prompt NODE_VERSION "Node.js version" "24" "$FLAG_NODE"

APP_PORT=""
API_PORT=""
DB_PROVIDER=""
DB_LAYER="prisma"
DB_LABEL=""
DB_PORT=""
DB_URL_SCHEME=""
DATABASE_URL=""
DB_BUILD_URL=""
USE_TUNNEL=0
DB_TUNNEL_HOSTNAME=""
DB_TUNNEL_PORT=""

# Dev database through a Cloudflare Access tunnel. Postgres only. Sets USE_TUNNEL, DB_TUNNEL_*.
resolve_tunnel() {
  local answer
  if [[ "$DB_PROVIDER" == "sqlite" ]]; then
    [[ ! "$FLAG_TUNNEL" =~ ^[Yy]$ ]] || error "--tunnel needs a PostgreSQL or MySQL database (--db postgres|mysql)"
    return 0
  fi
  explain "$FLAG_TUNNEL" "Dev through a tunnel: which database your dev server talks to." \
    "Yes: dev runs against a remote dev database through Cloudflare Access. Needs the Access hostname and a service token (CF_ACCESS_CLIENT_ID and CF_ACCESS_CLIENT_SECRET) and cloudflared." \
    "No: dev runs against a local database server. Needs it installed on this machine." \
    "Default: no. A tunnel needs infrastructure that may not exist yet. The tunnel host is never hard-coded, and the dev database must be separate from production." \
    "Switching later: cheap. It adds or removes one script, two env vars and the dev command."
  apply_yn answer "Develop against a database behind a Cloudflare Access tunnel? (Y/n)" "n" "$FLAG_TUNNEL"
  if [[ ! "$answer" =~ ^[Yy]$ ]]; then
    record_decision "Dev database" "local ${DB_LABEL}" "Needs ${DB_LABEL} installed locally." "cheap; add the tunnel script, env vars and dev command."
    return 0
  fi
  USE_TUNNEL=1
  apply_or_prompt DB_TUNNEL_HOSTNAME "Tunnel hostname (Cloudflare Access, e.g. db.example.com)" "" "$FLAG_TUNNEL_HOSTNAME"
  valid_tunnel_hostname "$DB_TUNNEL_HOSTNAME" \
    || error "Invalid tunnel hostname: $DB_TUNNEL_HOSTNAME (use the Access hostname, not an SSH alias)"
  apply_or_prompt DB_TUNNEL_PORT "Local tunnel port" "$DB_PORT" "$FLAG_TUNNEL_PORT"
  valid_port "$DB_TUNNEL_PORT" || error "Invalid tunnel port: $DB_TUNNEL_PORT"
  record_decision "Dev database" "remote dev ${DB_LABEL} through a Cloudflare Access tunnel (${DB_TUNNEL_HOSTNAME}, local port ${DB_TUNNEL_PORT})" "Needs a service token in .env.secrets; never production, keep the tunnel on 127.0.0.1." "cheap; remove the tunnel script, env vars and dev command."
}

# Database layer: Prisma (default) or raw pg with SQL migrations. Only vite with PostgreSQL offers raw pg.
choose_db_layer() {
  local answer
  DB_LAYER="prisma"
  if [[ "$TEMPLATE" != "vite" || "$DB_PROVIDER" != "postgresql" ]]; then
    [[ -z "$FLAG_DB_LAYER" || "$FLAG_DB_LAYER" == "prisma" ]] \
      || error "--db-layer $FLAG_DB_LAYER needs the vite template with PostgreSQL (raw pg is not offered for $TEMPLATE with $DB_LABEL)"
    record_decision "Database layer" "Prisma (fixed for this template and database)" "Raw pg is offered only for vite with PostgreSQL." "costly; rewrite queries and migrations."
    return 0
  fi
  if [[ -n "$FLAG_DB_LAYER" ]]; then
    answer="$FLAG_DB_LAYER"
  elif [[ "$YES" -eq 1 ]]; then
    answer="prisma"
  else
    explain "" "Database layer: how the server talks to PostgreSQL and how the schema changes." \
      "1) prisma: Prisma ORM. Typed client, schema file, generated migrations. Default." \
      "2) pg: raw pg with hand-written SQL migrations (.up.sql and .down.sql), a small runner that refuses unsafe orders, and a CI check. Pick it for pgvector, reversible migrations or full SQL control. You write every query and map rows by hand." \
      "Default: 1 (prisma)." \
      "Switching later: costly. Queries, migrations, Docker, CI and docs all change."
    prompt DB_LAYER_CHOICE "Database layer (1 prisma, 2 pg)" "1"
    case "$DB_LAYER_CHOICE" in 1) answer="prisma" ;; 2) answer="pg" ;; *) answer="$DB_LAYER_CHOICE" ;; esac
  fi
  case "$answer" in
    prisma|pg) DB_LAYER="$answer" ;;
    *) error "Invalid database layer: $answer (use prisma or pg)" ;;
  esac
  if [[ "$DB_LAYER" == "pg" ]]; then
    record_decision "Database layer" "raw pg with SQL migrations" "You write every query and map rows by hand. Each migration needs a down file. The runner throws on unsafe orders." "costly; queries, migrations, Docker, CI and docs all change."
  else
    record_decision "Database layer" "Prisma" "A generated client and schema file; hand-written SQL is limited to migrations." "costly; queries, migrations, Docker, CI and docs all change."
  fi
}

# Database for the web templates. Order is the menu order; the first entry is the default.
choose_database() {
  local options choice
  if [[ "$TEMPLATE" == "vite" ]]; then
    options=(postgres mysql)
  else
    options=(sqlite postgres mysql)
  fi

  if [[ -n "$FLAG_DB" ]]; then
    choice="$FLAG_DB"
  elif [[ "$YES" -eq 1 ]]; then
    choice="${options[0]}"
  else
    if [[ "$TEMPLATE" == "vite" ]]; then
      explain "" "Database: where the app stores its data." \
        "1) postgres: PostgreSQL server. Strong default, extensions such as pgvector. A later question picks Prisma or raw pg." \
        "2) mysql: MySQL or MariaDB server. Pick it when your host only offers MySQL. CI does not yet apply migrations against MySQL." \
        "SQLite is not offered here: this template runs an API server that needs a network database." \
        "Default: 1 (postgres)." \
        "Switching later: costly. The adapter, the migrations, the compose file and the CI service change, and data must be moved."
      prompt DB_CHOICE "Database (1 postgres, 2 mysql)" "1"
    else
      explain "" "Database: where the app stores its data. Prisma talks to it through a driver adapter." \
        "1) sqlite: one local file. No server to run. One app instance only, and it needs a persistent volume in production." \
        "2) postgres: PostgreSQL server. Needs one installed locally or a dev database reachable through a tunnel. Fits several instances, extensions and backups." \
        "3) mysql: MySQL or MariaDB server. Pick it when your host only offers MySQL. CI does not yet apply migrations against MySQL." \
        "Default: 1 (sqlite), the fastest start for a single small app." \
        "Switching later: costly. Native column types, the adapter, migrations and the compose file change, and data must be moved."
      prompt DB_CHOICE "Database (1 sqlite, 2 postgres, 3 mysql)" "1"
    fi
    choice="$DB_CHOICE"
    if [[ "$choice" =~ ^[0-9]+$ ]]; then
      (( choice >= 1 && choice <= ${#options[@]} )) || error "Invalid database choice: $choice"
      choice="${options[$((choice - 1))]}"
    fi
  fi

  resolve_db "$choice"
  case " ${options[*]} " in
    *" ${choice/postgresql/postgres} "*) ;;
    *) error "The $TEMPLATE template does not support $choice (use: ${options[*]})" ;;
  esac

  case "$DB_PROVIDER" in
    sqlite)     record_decision "Database" "SQLite (file database)" "One app instance, no database server; production needs a persistent volume." "costly; native types, adapter, migrations and compose change, and data must be moved." ;;
    postgresql) record_decision "Database" "PostgreSQL" "Needs a server (local, or a dev database through a tunnel); fits several instances and extensions." "costly; native types, adapter, migrations and compose change, and data must be moved." ;;
    mysql)      record_decision "Database" "MySQL / MariaDB (Prisma adapter-mariadb)" "Needs a server (local, or a dev database through a tunnel). CI does not yet apply migrations against MySQL: the workflow only starts PostgreSQL." "costly; native types, adapter, migrations and compose change, and data must be moved." ;;
  esac
  choose_db_layer
  record_decision "Seed data" "seed migrations for the default rows the app needs" "Every environment gets the rows; a seed script or code constant only appears where it runs, so production can miss it." "cheap while there are few defaults; list them in docs/."
}

if [[ "$TEMPLATE" == "vite" ]]; then
  apply_or_prompt APP_PORT "Frontend port" "5173" "$FLAG_APP_PORT"
  apply_or_prompt API_PORT "API port" "3001" "$FLAG_API_PORT"
  choose_database
  resolve_tunnel
  apply_or_prompt DATABASE_URL "DATABASE_URL" \
    "${DATABASE_URL/127.0.0.1:${DB_PORT}/127.0.0.1:${DB_TUNNEL_PORT:-$DB_PORT}}" "$FLAG_DATABASE_URL"
elif [[ "$TEMPLATE" == "nextjs" ]]; then
  apply_or_prompt APP_PORT "App port" "3000" "$FLAG_APP_PORT"
  choose_database
  resolve_tunnel
  apply_or_prompt DATABASE_URL "DATABASE_URL" \
    "${DATABASE_URL/127.0.0.1:${DB_PORT}/127.0.0.1:${DB_TUNNEL_PORT:-$DB_PORT}}" "$FLAG_DATABASE_URL"
fi

if [[ "$TEMPLATE" == "cli" ]]; then
  resolve_deploy "none"
elif [[ -n "$FLAG_DEPLOY" ]]; then
  resolve_deploy "$FLAG_DEPLOY"
elif [[ "$YES" -eq 1 ]]; then
  resolve_deploy "docker-compose"
else
  explain "" "Production deployment: provider for main." \
    "1) hostinger: GitHub Actions builds and deploys the image through the API." \
    "2) docker: GitHub Actions calls the Compose deployment API; the platform builds." \
    "3) none: no production deployment." \
    "Default: 2 (docker). Switching later requires configuring the new provider."
  prompt DEPLOY_CHOICE "Production (1 hostinger, 2 docker, 3 none)" "2"
  resolve_deploy "$DEPLOY_CHOICE"
fi
PRODUCTION_SCHEME="$DEPLOY_SCHEME"
PRODUCTION_LABEL="$DEPLOY_SCHEME_LABEL"
if [[ "$TEMPLATE" == "cli" ]]; then
  [[ -z "$FLAG_STAGING" || "$FLAG_STAGING" == "none" ]] || error "CLI templates do not support staging deployment"
  resolve_deploy none
elif [[ "$PRODUCTION_SCHEME" == "none" && -z "$FLAG_STAGING" ]]; then
  resolve_deploy none
elif [[ -n "$FLAG_STAGING" ]]; then
  resolve_deploy "$FLAG_STAGING"
elif [[ "$YES" -eq 1 ]]; then
  resolve_deploy docker-compose
else
  explain "" "Staging deployment: provider for the staging branch." \
    "1) hostinger: API deployment to a separate stack." \
    "2) docker: Compose API deployment to a separate service." \
    "3) none: no staging deployment." \
    "Default: 2 (docker). Switching later requires configuring the new provider."
  prompt STAGING_CHOICE "Staging (1 hostinger, 2 docker, 3 none)" "2"
  resolve_deploy "$STAGING_CHOICE"
fi
STAGING_SCHEME="$DEPLOY_SCHEME"
STAGING_LABEL="$DEPLOY_SCHEME_LABEL"
record_decision "Production" "$PRODUCTION_LABEL" "Deployment branch: main." "Change the provider and environment configuration."
record_decision "Staging" "$STAGING_LABEL" "Deployment branch: staging." "Change the provider and environment configuration."
# Select a CI tier and retain the union of both providers.
resolve_deploy "$PRODUCTION_SCHEME"
if [[ "$PRODUCTION_SCHEME" == "none" ]]; then resolve_deploy "$STAGING_SCHEME"; fi
USE_HOSTINGER=0
USE_DOKPLOY=0
USE_DOKPLOY_API=0
[[ "$PRODUCTION_SCHEME" == "hostinger" || "$STAGING_SCHEME" == "hostinger" ]] && USE_HOSTINGER=1
[[ "$PRODUCTION_SCHEME" == "docker-compose" || "$STAGING_SCHEME" == "docker-compose" ]] && USE_DOKPLOY=1
[[ "$PRODUCTION_LABEL" == "Dokploy" || "$STAGING_LABEL" == "Dokploy" ]] && USE_DOKPLOY_API=1
DEPLOY_SCHEME_LABEL="Production: $PRODUCTION_LABEL; staging: $STAGING_LABEL"

VERSIONING="semver"
if [[ -n "$FLAG_VERSIONING" ]]; then
  VERSIONING="$FLAG_VERSIONING"
elif [[ "$YES" -eq 0 ]]; then
  explain "" "Versioning: how a release is numbered. Decided once; the two modes never run together in one repo." \
    "1) semver: 1.4.2, bumped by feat or fix. Fits apps with release notes or an API others depend on. Needs discipline on bumps." \
    "2) build: 'Build n - YYMMDDhhmm', written by a pre-commit hook. Fits internal tools with one deploy line. No bump decisions. It says when, not what changed." \
    "Default: 1 (semver). Most projects want release notes." \
    "Switching later: possible but deliberate. It touches the hook, the footer, CI and the docs."
  prompt VERSIONING_CHOICE "Versioning (1 semver, 2 build)" "1"
  case "$VERSIONING_CHOICE" in 1) VERSIONING="semver" ;; 2) VERSIONING="build" ;; *) VERSIONING="$VERSIONING_CHOICE" ;; esac
fi
case "$VERSIONING" in
  semver)
    record_decision "Versioning" "semver" "Version lives in package.json, bumped by hand once per branch in its last commit (no separate commit); release notes read from one source." "deliberate; touches the hook, footer, CI and docs." ;;
  build)
    record_decision "Versioning" "build number (Build n - YYMMDDhhmm)" "A pre-commit hook writes it; no package.json bump and no version commit. It says when, not what changed." "deliberate; touches the hook, footer, CI and docs." ;;
  *) error "Invalid versioning: $VERSIONING (semver or build)" ;;
esac
case "$TEMPLATE" in
  nextjs) BUILD_INFO="lib/build-info.json" ;;
  *)      BUILD_INFO="src/build-info.json" ;;
esac

echo ""
if [[ -d "$WORKFLOWS_ROOT" ]]; then
  explain "$FLAG_CI" "CI/CD: GitHub Actions workflows that lint, typecheck, test and build on every push." \
    "Yes: workflows are copied into .github. The production and staging providers decide which deployment workflows are included." \
    "No: you run the checks by hand or add CI later." \
    "Default: yes. A failed check stops a broken change before it ships." \
    "Switching later: cheap. Copy the workflow files from workflow-templates."
  apply_yn INCLUDE_CICD "Include CI/CD workflows? (Y/n)" "Y" "$FLAG_CI"
else
  warn "workflow-templates submodule not initialised — run: git submodule update --init"
  INCLUDE_CICD="n"
fi

RUNNER="github"
RUNNER_LABEL="GitHub-hosted"
if [[ "$INCLUDE_CICD" =~ ^[Yy]$ ]]; then
  if [[ -n "$FLAG_RUNNER" ]]; then
    resolve_runner "$FLAG_RUNNER"
  elif [[ "$YES" -eq 0 ]]; then
    explain "" "CI runner: the machine that runs the workflows." \
      "1) github: GitHub-hosted (ubuntu-latest). Nothing to set up. Uses Actions minutes." \
      "2) self-hosted: your own runner (label homelab), under the gh-runner user. Free minutes and a Docker layer cache, but you must register a runner for the repo before the first push or jobs stay queued. Private repos you control only." \
      "Default: 1 (github), because it needs no setup." \
      "Switching later: cheap. It changes the runs-on lines in the workflows."
    prompt RUNNER_CHOICE "CI runner (1 github, 2 self-hosted)" "1"
    resolve_runner "$RUNNER_CHOICE"
  fi
  if [[ "$RUNNER" == "self-hosted" ]]; then
    record_decision "CI runner" "self-hosted (label homelab, user gh-runner)" "Register a runner for the repo before the first push; private repos only." "cheap; change runs-on in the workflows."
  else
    record_decision "CI runner" "GitHub-hosted (ubuntu-latest)" "No setup; uses Actions minutes." "cheap; change runs-on in the workflows."
  fi
fi

echo ""
explain "$FLAG_BUMP" "Dependency versions: which versions the new project starts on." \
  "Yes: pnpm update --latest. Newest releases. Needs network, and a new major can break the template (prisma is re-pinned to @prisma/client)." \
  "No: the versions pinned in the template. Reproducible, but they age between template updates." \
  "Default: yes. A new project should not start outdated." \
  "Switching later: cheap. Run pnpm update --latest, or revert the lockfile."
apply_yn BUMP_DEPS "Bump dependencies to npm latest? (Y/n)" "Y" "$FLAG_BUMP"

# ── Summary ───────────────────────────────────────────────────────────────────

echo ""
echo -e "${BOLD}Summary${RESET}"
echo "  Template:       $TEMPLATE"
echo "  Name:           $PROJECT_NAME"
echo "  Title:          $PROJECT_TITLE"
echo "  Directory:      $TARGET_DIR"
[[ -n "$APP_PORT" ]] && echo "  App port:       $APP_PORT"
[[ -n "$API_PORT" ]] && echo "  API port:       $API_PORT"
[[ -n "$DB_PROVIDER" ]] && echo "  DB provider:    $DB_PROVIDER"
[[ "$USE_TUNNEL" -eq 1 ]] && echo "  DB tunnel:      $DB_TUNNEL_HOSTNAME (local port $DB_TUNNEL_PORT)"
echo "  Deploy:         $DEPLOY_SCHEME_LABEL"
echo "  Versioning:     $VERSIONING"
[[ "$INCLUDE_CICD" =~ ^[Yy]$ ]] && echo "  CI runner:      $RUNNER_LABEL"
echo "  Node version:   $NODE_VERSION"
echo "  pnpm version:   $PNPM_VERSION"
if [[ "$BUMP_DEPS" =~ ^[Yy]$ ]]; then
  echo "  Deps:           npm latest (pnpm update --latest)"
else
  echo "  Deps:           template pins"
fi
echo ""
if [[ "$YES" -eq 1 ]]; then
  CONFIRM="Y"
else
  apply_yn CONFIRM "Proceed?" "Y"
fi
[[ "$CONFIRM" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }

# ── Copy template ─────────────────────────────────────────────────────────────

info "Copying template ${TEMPLATE} → ${TARGET_DIR}"
cp -r "$TEMPLATES_DIR/$TEMPLATE" "$TARGET_DIR"

# Keep public/.gitkeep so Docker COPY public/ has a directory in git.
find "$TARGET_DIR" -path '*/components/ui/.gitkeep' -delete

if [[ "$DEPLOY_SCHEME" == "none" ]]; then
  rm -rf "$TARGET_DIR/docker" \
    "$TARGET_DIR/Dockerfile" \
    "$TARGET_DIR/docker-compose.hostinger.yml" \
    "$TARGET_DIR/docker-compose.dokploy.yml" \
    "$TARGET_DIR/docker-compose.override.yml" \
    "$TARGET_DIR/.dockerignore" \
    "$TARGET_DIR/docs/DOCKER.md"
  rmdir "$TARGET_DIR/docs" 2>/dev/null || true
else
  if [[ "$PRODUCTION_SCHEME" != "none" ]]; then
    provider="$PRODUCTION_SCHEME"
    [[ "$provider" == "docker-compose" ]] && provider=dokploy
    cp "$TARGET_DIR/docker-compose.$provider.yml" "$TARGET_DIR/docker-compose.yml"
  fi
  if [[ "$STAGING_SCHEME" != "none" ]]; then
    provider="$STAGING_SCHEME"
    [[ "$provider" == "docker-compose" ]] && provider=dokploy
    sed 's/{{PROJECT_NAME}}/{{PROJECT_NAME}}-staging/g' "$TARGET_DIR/docker-compose.$provider.yml" > "$TARGET_DIR/docker-compose.staging.yml"
    if [[ "$PRODUCTION_SCHEME" == "none" ]]; then
      cp "$TARGET_DIR/docker-compose.staging.yml" "$TARGET_DIR/docker-compose.yml"
    fi
  fi
  rm -f "$TARGET_DIR/docker-compose.hostinger.yml" "$TARGET_DIR/docker-compose.dokploy.yml"
  if [[ "$DEPLOY_SCHEME" == "hostinger" ]]; then rm -f "$TARGET_DIR/docker-compose.override.yml"; fi
  chmod +x "$TARGET_DIR/docker/entrypoint.sh"
fi

# ── Render template vars ──────────────────────────────────────────────────────

info "Rendering template variables"
render "$TARGET_DIR" \
  "{{PROJECT_NAME}}"  "$PROJECT_NAME" \
  "{{PROJECT_TITLE}}" "$PROJECT_TITLE" \
  "{{PNPM_VERSION}}"  "$PNPM_VERSION" \
  "{{NODE_VERSION}}"  "$NODE_VERSION" \
  "{{DB_PROVIDER}}"   "$DB_PROVIDER" \
  "{{BUILD_INFO}}"    "$BUILD_INFO" \
  "{{DB_LABEL}}"      "$DB_LABEL" \
  "{{DB_PORT}}"       "$DB_PORT" \
  "{{DB_URL_SCHEME}}" "$DB_URL_SCHEME" \
  "{{DB_BUILD_URL}}"  "$DB_BUILD_URL" \
  "{{DATABASE_URL}}"  "$DATABASE_URL" \
  "{{APP_PORT}}"      "$APP_PORT" \
  "{{API_PORT}}"      "$API_PORT" \
  "{{DEPLOY_SCHEME}}" "$DEPLOY_SCHEME_LABEL" \
  "{{DB_TUNNEL_HOSTNAME}}" "$DB_TUNNEL_HOSTNAME" \
  "{{DB_TUNNEL_PORT}}" "$DB_TUNNEL_PORT"

# ── Drop what the chosen options do not use ──────────────────────────────────

if [[ "$TEMPLATE" != "cli" ]]; then
  FEATURES=("$VERSIONING")
  [[ "$DB_LAYER" == "pg" ]] && FEATURES+=(pg) || FEATURES+=(prisma)
  [[ "$USE_HOSTINGER" == "1" ]] && FEATURES+=(hostinger)
  [[ "$USE_DOKPLOY" == "1" ]] && FEATURES+=(dokploy)
  [[ "$USE_DOKPLOY_API" == "1" ]] && FEATURES+=(dokploy-api)
  [[ "$DEPLOY_SCHEME" != "none" ]] && FEATURES+=(docker)
  [[ "$USE_TUNNEL" -eq 1 ]] && FEATURES+=(tunnel)
  [[ "$DB_PROVIDER" == "sqlite" ]] && FEATURES+=(sqlite)
  [[ "$DB_PROVIDER" == "postgresql" ]] && FEATURES+=(postgres)
  [[ "$DB_PROVIDER" == "mysql" ]] && FEATURES+=(mysql)

  info "Stripping unused options (kept: ${FEATURES[*]})"
  strip_blocks "$TARGET_DIR" "${FEATURES[@]}"

  if [[ "$USE_TUNNEL" -eq 1 ]]; then
    if [[ "$TEMPLATE" == "vite" ]]; then
      edit_package_json "$TARGET_DIR" \
        'p.scripts["dev:all"] = "concurrently --kill-others-on-fail -n tunnel,web,server -c yellow,cyan,magenta \"pnpm dev:tunnel\" \"pnpm dev:web\" \"pnpm dev:server\"";'
    else
      edit_package_json "$TARGET_DIR" \
        'p.scripts["dev:web"] = p.scripts.dev; p.scripts.dev = "concurrently --kill-others-on-fail -n tunnel,web -c yellow,cyan \"pnpm dev:tunnel\" \"pnpm dev:web\"";'
    fi
  else
    rm -f "$TARGET_DIR/scripts/dev-tunnel.mjs"
    edit_package_json "$TARGET_DIR" 'delete p.scripts["dev:tunnel"];'
    if [[ "$TEMPLATE" == "nextjs" ]]; then
      edit_package_json "$TARGET_DIR" 'delete p.devDependencies.concurrently;'
    fi
  fi

  # Keep the Prisma client file and dependencies of the chosen database only.
  if [[ "$TEMPLATE" == "nextjs" ]]; then CLIENT_DIR="$TARGET_DIR/lib"; else CLIENT_DIR="$TARGET_DIR/server/src/lib"; fi
  case "$DB_PROVIDER" in
    sqlite)
      mv "$CLIENT_DIR/prisma.sqlite.ts" "$CLIENT_DIR/prisma.ts"
      rm -f "$CLIENT_DIR/prisma.mysql.ts"
      # @db.* native types are server-database only; the SQLite provider rejects them.
      sed -i.bak -E 's/ @db\.[A-Za-z]+(\([0-9, ]*\))?//' "$TARGET_DIR/prisma/schema.prisma"
      rm -f "$TARGET_DIR/prisma/schema.prisma.bak"
      edit_package_json "$TARGET_DIR" \
        'delete p.dependencies["@prisma/adapter-pg"]; delete p.dependencies.pg; delete p.devDependencies["@types/pg"];'
      ;;
    postgresql)
      rm -f "$CLIENT_DIR/prisma.sqlite.ts" "$CLIENT_DIR/prisma.mysql.ts"
      edit_package_json "$TARGET_DIR" \
        'delete p.dependencies["@prisma/adapter-better-sqlite3"]; delete p.devDependencies["@types/better-sqlite3"];'
      ;;
    mysql)
      mv "$CLIENT_DIR/prisma.mysql.ts" "$CLIENT_DIR/prisma.ts"
      rm -f "$CLIENT_DIR/prisma.sqlite.ts"
      edit_package_json "$TARGET_DIR" \
        'for (const k of ["@prisma/adapter-pg", "@prisma/adapter-better-sqlite3", "pg"]) delete p.dependencies[k];
         for (const k of ["@types/pg", "@types/better-sqlite3"]) delete p.devDependencies[k];
         p.dependencies["@prisma/adapter-mariadb"] = p.dependencies["@prisma/client"];
         p.dependencies = Object.fromEntries(Object.entries(p.dependencies).sort(([a], [b]) => a.localeCompare(b)));'
      ;;
  esac
  # Raw pg: swap Prisma for the pg client, SQL migrations and the runner.
  if [[ "$DB_LAYER" == "pg" ]]; then
    info "Replacing Prisma with raw pg (SQL migrations)"
    rm -r "$TARGET_DIR/prisma"
    rm -f "$TARGET_DIR/prisma.config.ts" "$TARGET_DIR/server/src/lib/prisma.ts" "$TARGET_DIR/server/src/lib/prisma.mysql.ts"
    cp -R "$SCRIPT_DIR/shared/rawpg-vite/." "$TARGET_DIR/"
    sed -i.bak "s/{{PROJECT_NAME}}/$PROJECT_NAME/g" "$TARGET_DIR/server/src/auth/session.ts"
    rm -f "$TARGET_DIR/server/src/auth/session.ts.bak"
    sed -i.bak '/prisma/d' "$TARGET_DIR/pnpm-workspace.yaml"
    sed -i.bak 's/"prisma.config.ts", //' "$TARGET_DIR/tsconfig.json"
    rm -f "$TARGET_DIR/pnpm-workspace.yaml.bak" "$TARGET_DIR/tsconfig.json.bak"
    edit_package_json "$TARGET_DIR" '
      for (const k of Object.keys(p.scripts)) if (k.startsWith("prisma:")) delete p.scripts[k];
      delete p.scripts.postinstall;
      p.scripts["dev:server"] = "tsx watch server/src/index.ts";
      p.scripts.typecheck = "pnpm db:check && tsc -p tsconfig.json --noEmit && tsc -p server/tsconfig.json --noEmit";
      p.scripts["db:migrate"] = "node scripts/db-migrate.mjs up";
      p.scripts["db:migrate:down"] = "node scripts/db-migrate.mjs down";
      p.scripts["db:migrate:status"] = "node scripts/db-migrate.mjs status";
      p.scripts["db:migrate:new"] = "node scripts/db-migrate-new.mjs";
      delete p.dependencies["@prisma/adapter-pg"]; delete p.dependencies["@prisma/client"]; delete p.devDependencies.prisma;
      p.dependencies = Object.fromEntries(Object.entries(p.dependencies).sort(([a], [b]) => a.localeCompare(b)));'
  fi
  if [[ "$TEMPLATE" == "nextjs" && "$DB_PROVIDER" != "sqlite" && "$DEPLOY_SCHEME" != "none" ]]; then
    for compose in "$TARGET_DIR"/docker-compose*.yml; do
      sed -i.bak 's|\${DATABASE_URL:-file:/data/app.db}|\${DATABASE_URL}|' "$compose"
      rm -f "$compose.bak"
    done
  fi

  check_leftovers "$TARGET_DIR" || error "Scaffold left references to options you did not choose (see above)"
else
  strip_blocks "$TARGET_DIR" "$VERSIONING"
fi

# ── Build-number versioning ───────────────────────────────────────────────────

if [[ "$VERSIONING" == "build" ]]; then
  info "Setting up build-number versioning ($BUILD_INFO)"
  mkdir -p "$TARGET_DIR/scripts"
  copy_rendered "$SCRIPT_DIR/shared/build-info.mjs" "$TARGET_DIR/scripts/build-info.mjs"
  printf 'node scripts/build-info.mjs %s\ngit add %s\n' "$BUILD_INFO" "$BUILD_INFO" >> "$TARGET_DIR/.husky/pre-commit"
fi

# CI (pnpm/action-setup) and the Docker image (corepack) read the pnpm version from here.
PNPM_FULL="$(resolve_pnpm_full "$PNPM_VERSION")" \
  || error "Cannot resolve a full pnpm version for '$PNPM_VERSION'. Pass --pnpm x.y.z"
edit_package_json "$TARGET_DIR" "p.packageManager = \"pnpm@${PNPM_FULL}\";"

# ── CI/CD workflows ────────────────────────────────────────────────────────────

if [[ "$INCLUDE_CICD" =~ ^[Yy]$ ]]; then
  info "Copying CI/CD workflows ($WORKFLOW_TIER)"
  mkdir -p "$TARGET_DIR/.github/workflows"
  ci_source="$WORKFLOWS_ROOT/$WORKFLOW_TIER/ci.yml"
  if [[ "$USE_HOSTINGER" == "1" || "$USE_DOKPLOY_API" == "1" ]]; then
    # Both web CI tiers have the same checks; this source documents CI-gated deployment.
    ci_source="$WORKFLOWS_ROOT/docker-hostinger/ci.yml"
  fi
  copy_rendered "$ci_source" "$TARGET_DIR/.github/workflows/ci.yml"
  if [[ "$STAGING_SCHEME" != "none" ]]; then
    sed -i.bak 's/branches: \[main\]/branches: [main, staging]/' "$TARGET_DIR/.github/workflows/ci.yml"
    unlink "$TARGET_DIR/.github/workflows/ci.yml.bak"
  fi
  copy_rendered "$WORKFLOWS_ROOT/dependabot.yml" "$TARGET_DIR/.github/dependabot.yml"

  if [[ "$USE_HOSTINGER" == "1" || "$USE_DOKPLOY_API" == "1" ]]; then
    mkdir -p "$TARGET_DIR/.github/scripts"
    copy_rendered "$WORKFLOWS_ROOT/scripts/deploy-gate.sh" "$TARGET_DIR/.github/scripts/deploy-gate.sh"
    chmod +x "$TARGET_DIR/.github/scripts/deploy-gate.sh"
    for environment in production staging; do
      if [[ "$environment" == "production" ]]; then
        [[ "$PRODUCTION_LABEL" != "Coolify" ]] || continue
        provider="$PRODUCTION_SCHEME"; branch=main; compose=docker-compose.yml; project="$PROJECT_NAME"
      else
        [[ "$STAGING_LABEL" != "Coolify" ]] || continue
        provider="$STAGING_SCHEME"; branch=staging; compose=docker-compose.staging.yml; project="$PROJECT_NAME-staging"
      fi
      [[ "$provider" != "none" ]] || continue
      if [[ "$provider" == "hostinger" ]]; then
        source="$WORKFLOWS_ROOT/docker-hostinger/deploy.yml"
      else
        source="$SCRIPT_DIR/shared/deploy-dokploy.yml"
      fi
      workflow="$TARGET_DIR/.github/workflows/deploy-$environment.yml"
      image_tag_prefix=""
      [[ "$environment" == "staging" ]] && image_tag_prefix="staging-"
      sed -e "s/branches: \[main\]/branches: [$branch]/g" \
        -e "s|refs/heads/main|refs/heads/$branch|g" \
        -e "s/from main/from $branch/g" \
        -e "s/to main/to $branch/g" \
        -e "s/Require main/Require $branch/g" \
        -e "s/name: deploy$/name: $environment/" \
        -e "s/docker-compose.yml/$compose/g" \
        -e "s|.github/workflows/deploy.yml|.github/workflows/deploy-$environment.yml|g" \
        -e "s/{{PROJECT_NAME}}/$project/g" \
        -e "s/^name: Deploy (Hostinger)/name: Deploy ($environment - Hostinger)/" \
        -e "s/^name: Deploy (Dokploy)/name: Deploy ($environment - Dokploy)/" \
        -e "s/candidate-/candidate-$image_tag_prefix/g" \
        -e 's/:${{ github.sha }}/:'"$image_tag_prefix"'${{ github.sha }}/g' \
        -e "s/:latest/:${image_tag_prefix}latest/g" \
        -e "s/-prod$/-$environment/" \
        "$source" > "$workflow"
      echo "  wrote $workflow"
    done
  fi

  if [[ "$RUNNER" == "self-hosted" ]]; then
    info "Converting workflows to the self-hosted runner"
    convert_to_self_hosted "$TARGET_DIR/.github/workflows"
  fi

  render "$TARGET_DIR/.github" \
    "{{PROJECT_NAME}}"  "$PROJECT_NAME" \
    "{{PROJECT_TITLE}}" "$PROJECT_TITLE" \
    "{{PNPM_VERSION}}"  "$PNPM_VERSION" \
    "{{NODE_VERSION}}"  "$NODE_VERSION" \
    "{{DB_PROVIDER}}"   "$DB_PROVIDER" \
    "{{DATABASE_URL}}"  "$DATABASE_URL" \
    "{{APP_PORT}}"      "$APP_PORT" \
    "{{API_PORT}}"      "$API_PORT" \
    "{{DEPLOY_SCHEME}}" "$DEPLOY_SCHEME_LABEL"
fi

if [[ "$INCLUDE_CICD" =~ ^[Yy]$ ]]; then
  record_decision "CI/CD" "included (${WORKFLOW_TIER})" "Workflows live in .github; a failed check stops the change." "cheap; copy or delete the workflow files."
else
  record_decision "CI/CD" "not included" "Checks run by hand." "cheap; copy the workflow files from workflow-templates."
fi
if [[ "$BUMP_DEPS" =~ ^[Yy]$ ]]; then
  record_decision "Dependencies" "bumped to npm latest at scaffold time" "Newest releases; prisma pinned to @prisma/client." "cheap; pnpm update, or revert the lockfile."
else
  record_decision "Dependencies" "template pins" "Reproducible, older." "cheap; run pnpm update --latest."
fi
write_decisions "$TARGET_DIR"

# ── Env files ────────────────────────────────────────────────────────────────

if [[ "$TEMPLATE" == "vite" || "$TEMPLATE" == "nextjs" ]]; then
  cp "$TARGET_DIR/.env.vars.example" "$TARGET_DIR/.env.vars"
  cp "$TARGET_DIR/.env.secrets.example" "$TARGET_DIR/.env.secrets"
  fill_blank_secret "$TARGET_DIR/.env.secrets" SESSION_SECRET
  fill_blank_secret "$TARGET_DIR/.env.secrets" NEXTAUTH_SECRET
  info "Created .env.vars and .env.secrets from examples (generated session secrets)"
fi

# ── Git init ───────────────────────────────────────────────────────────────────

info "Initialising git repository"
git -C "$TARGET_DIR" init

if [[ "$VERSIONING" == "build" ]]; then
  ( cd "$TARGET_DIR" && node scripts/build-info.mjs "$BUILD_INFO" )
fi

if [[ "$BUMP_DEPS" =~ ^[Yy]$ ]]; then
  info "Bumping dependencies to npm latest"
  if ( cd "$TARGET_DIR" && pnpm update --latest ); then
    if [[ "$TEMPLATE" != "cli" && "$DB_LAYER" != "pg" ]]; then
      # The `prisma` CLI dist-tag can run ahead of @prisma/client (pre-release major). Pin it to the client.
      edit_package_json "$TARGET_DIR" \
        'p.devDependencies.prisma = p.dependencies["@prisma/client"];'
      ( cd "$TARGET_DIR" && pnpm install ) || warn "pnpm install after pinning prisma failed."
    fi
    success "package.json and pnpm-lock.yaml now use current npm latest (prisma pinned to @prisma/client)"
  else
    warn "Bump failed (offline or registry error). Keeping template pins."
    warn "Later: cd ${TARGET_DIR} && pnpm update --latest"
    ( cd "$TARGET_DIR" && pnpm install ) || warn "pnpm install also failed."
  fi
else
  info "Installing dependencies (template pins)"
  if ( cd "$TARGET_DIR" && pnpm install ); then
    success "pnpm-lock.yaml written from template pins"
  else
    warn "pnpm install failed (offline or registry error)."
    warn "Later: cd ${TARGET_DIR} && pnpm install"
  fi
fi

if [[ "$VERSIONING" == "build" ]]; then
  # The shared script is written in one style; match this template's prettier config.
  ( cd "$TARGET_DIR" && ./node_modules/.bin/prettier --write scripts/build-info.mjs >/dev/null ) \
    || warn "Could not format scripts/build-info.mjs; run: pnpm exec prettier --write scripts/build-info.mjs"
fi

git -C "$TARGET_DIR" add .
git -C "$TARGET_DIR" commit -m "Initial commit."

# ── Done ───────────────────────────────────────────────────────────────────────

echo ""
success "Project scaffolded at ${TARGET_DIR}"
echo ""
REL_DIR="$(realpath --relative-to="$PWD" "$TARGET_DIR" 2>/dev/null || echo "$TARGET_DIR")"
echo -e "${BOLD}Next steps:${RESET}"

if [[ "$TEMPLATE" == "cli" ]]; then
  echo "  1. cd ${REL_DIR}"
  echo "  2. pnpm install"
  echo "  3. pnpm dev"
elif [[ "$TEMPLATE" == "vite" ]]; then
  echo "  1. cd ${REL_DIR}"
  echo "  2. Fill in .env.vars and .env.secrets, then pnpm env:merge"
  if [[ "$DB_PROVIDER" == "mysql" ]]; then
    echo "  3. Create the MySQL database (the migrating user needs CREATE for the shadow database):"
    echo "       mysql -e 'CREATE DATABASE \`${PROJECT_NAME}\`'"
  else
    echo "  3. Create the PostgreSQL database:"
    echo "       createdb ${PROJECT_NAME}"
  fi
  echo "  4. pnpm install"
  if [[ "$DB_LAYER" == "pg" ]]; then
    echo "  5. pnpm db:migrate  # applies db/migrations; new ones: pnpm db:migrate:new <name>"
  else
    echo "  5. pnpm prisma:migrate  # commit the migration files"
  fi
  echo "  6. pnpm dev:all"
else
  echo "  1. cd ${REL_DIR}"
  echo "  2. Fill in .env.vars and .env.secrets, then pnpm env:merge"
  if [[ "$DB_PROVIDER" == "postgresql" || "$DB_PROVIDER" == "mysql" ]]; then
    if [[ "$DB_PROVIDER" == "mysql" ]]; then
      echo "  3. Create the MySQL database (the migrating user needs CREATE for the shadow database):"
      echo "       mysql -e 'CREATE DATABASE \`${PROJECT_NAME}\`'"
    else
      echo "  3. Create the PostgreSQL database:"
      echo "       createdb ${PROJECT_NAME}"
    fi
    echo "  4. pnpm install"
    echo "  5. pnpm prisma:migrate  # or prisma:push for local-only"
    echo "  6. pnpm dev"
  else
    echo "  3. pnpm install"
    echo "  4. pnpm prisma:migrate"
    echo "  5. pnpm dev"
  fi
fi

if [[ "$TEMPLATE" == "vite" ]]; then
  echo ""
  echo "  Google OAuth: frontend origin http://localhost:${APP_PORT}"
  echo "  (GIS flow; no redirect URI)"
elif [[ "$TEMPLATE" == "nextjs" ]]; then
  echo ""
  echo "  Google OAuth redirect URI:"
  echo "    http://localhost:${APP_PORT}/api/auth/callback/google"
fi

if [[ "$USE_TUNNEL" -eq 1 ]]; then
  echo ""
  echo "  DB tunnel: set CF_ACCESS_CLIENT_ID and CF_ACCESS_CLIENT_SECRET in .env.secrets,"
  echo "             set DATABASE_URL (user, password), install cloudflared, then pnpm env:merge."
  echo "             Skip the database creation: it already exists behind ${DB_TUNNEL_HOSTNAME}."
fi

if [[ "$RUNNER" == "self-hosted" && "$INCLUDE_CICD" =~ ^[Yy]$ ]]; then
  echo ""
  echo "  Self-hosted runner: register one for this repo BEFORE the first push"
  echo "  (Settings > Actions > Runners, labels: ${SELF_HOSTED_RUNS_ON}), or jobs stay queued."
  echo "  Private repos you control only. Keep pull_request_target out of the workflows."
fi

if [[ "$USE_HOSTINGER" == "1" ]]; then
  echo ""
  echo "  Docker: see docs/DOCKER.md"
  echo "  Hostinger: GitHub environments 'production' / 'staging' (HOSTINGER_*, TRAEFIK_*, app secrets),"
  echo "             VPS deploy key on the repo, docker login ghcr.io on the VPS"
fi
if [[ "$USE_DOKPLOY" == "1" ]]; then
  echo ""
  echo "  Docker: see docs/DOCKER.md"
  echo "  Compose: configure each selected environment and see docs/DOCKER.md"
fi
echo ""

# One-line machine-readable summary for agents and scripts.
node -e '
  const [dir, template, name, db, deploy, tunnel, host, ci, versioning, layer, staging] = process.argv.slice(1);
  console.log("scaffold-result: " + JSON.stringify({
    dir, template, name, db: db || null, dbLayer: db ? layer : null, deploy, staging, tunnel: tunnel === "1" ? host : null,
    ci: ci === "Y", versioning: versioning || null,
  }));
' "$TARGET_DIR" "$TEMPLATE" "$PROJECT_NAME" "$DB_PROVIDER" "$PRODUCTION_SCHEME" "$USE_TUNNEL" "$DB_TUNNEL_HOSTNAME" "$([[ "$INCLUDE_CICD" =~ ^[Yy]$ ]] && echo Y || echo n)" "$VERSIONING" "$DB_LAYER" "$STAGING_SCHEME"
