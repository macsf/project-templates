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
  --db sqlite|postgres        nextjs only
  --database-url URL
  --tunnel / --no-tunnel      develop against a Postgres behind a Cloudflare Access tunnel
  --tunnel-hostname HOST      Cloudflare Access hostname of the database (implies --tunnel)
  --tunnel-port N             local port for the tunnel (default 5432)
  --app-port N
  --api-port N                vite only
  --deploy hostinger|docker-compose|none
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
      DEPLOY_SCHEME_LABEL="Dokploy / Coolify"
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
# gha buildx cache are replaced (layer cache persists on the runner).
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
      "$file"
    rm -f "${file}.bak"
    echo "  converted $file"
  done
}

resolve_db() {
  case "$1" in
    1|sqlite)
      DB_PROVIDER="sqlite"
      DATABASE_URL="file:./dev.db"
      ;;
    2|postgres|postgresql)
      DB_PROVIDER="postgresql"
      DATABASE_URL="postgresql://postgres:password@127.0.0.1:5432/${PROJECT_NAME}"
      ;;
    *) error "Invalid database: $1 (sqlite or postgres)" ;;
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
  [[ "$DEPLOY_SCHEME" == "hostinger" ]] || report "Hostinger references" 'hostinger'
  [[ "$DEPLOY_SCHEME" == "docker-compose" ]] || report "Dokploy references" 'dokploy'
  [[ "$DEPLOY_SCHEME" != "none" ]] || report "Docker references" 'docker-compose|docker compose|Dockerfile|DOCKER\.md|docker/entrypoint|host\.docker\.internal'
  [[ "$USE_TUNNEL" == "1" ]] || report "tunnel references" 'tunnel|cloudflared|CF_ACCESS'
  [[ "$DB_PROVIDER" != "postgresql" ]] || report "SQLite references" 'sqlite'
  [[ "$DB_PROVIDER" != "sqlite" ]] || report "PostgreSQL references" 'postgres|adapter-pg'
  return "$problems"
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
FLAG_DATABASE_URL=""
FLAG_TUNNEL=""
FLAG_TUNNEL_HOSTNAME=""
FLAG_TUNNEL_PORT=""
FLAG_APP_PORT=""
FLAG_API_PORT=""
FLAG_DEPLOY=""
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
    --database-url)  require_flag_value "$@"; FLAG_DATABASE_URL="$2"; shift 2 ;;
    --tunnel)        FLAG_TUNNEL="Y"; shift ;;
    --no-tunnel)     FLAG_TUNNEL="n"; shift ;;
    --tunnel-hostname) require_flag_value "$@"; FLAG_TUNNEL_HOSTNAME="$2"; FLAG_TUNNEL="Y"; shift 2 ;;
    --tunnel-port)   require_flag_value "$@"; FLAG_TUNNEL_PORT="$2"; shift 2 ;;
    --app-port)      require_flag_value "$@"; FLAG_APP_PORT="$2"; shift 2 ;;
    --api-port)      require_flag_value "$@"; FLAG_API_PORT="$2"; shift 2 ;;
    --deploy)        require_flag_value "$@"; FLAG_DEPLOY="$2"; shift 2 ;;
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
  echo ""
  echo -e "Choose template:"
  echo "  1) vite    — React + Express + Prisma (PostgreSQL)"
  echo "  2) nextjs  — Next.js App Router + NextAuth + Prisma"
  echo "  3) cli     — TypeScript command-line tool (no Docker)"
  echo ""
  prompt TEMPLATE_CHOICE "Template" "1"
  resolve_template "$TEMPLATE_CHOICE"
fi

echo ""
apply_or_prompt PNPM_VERSION "pnpm version" "10" "$FLAG_PNPM"
apply_or_prompt NODE_VERSION "Node.js version" "24" "$FLAG_NODE"

APP_PORT=""
API_PORT=""
DB_PROVIDER=""
DATABASE_URL=""
USE_TUNNEL=0
DB_TUNNEL_HOSTNAME=""
DB_TUNNEL_PORT=""

# Dev database through a Cloudflare Access tunnel. Postgres only. Sets USE_TUNNEL, DB_TUNNEL_*.
resolve_tunnel() {
  local answer
  apply_yn answer "Develop against a database behind a Cloudflare Access tunnel?" "n" "$FLAG_TUNNEL"
  [[ "$answer" =~ ^[Yy]$ ]] || return 0
  USE_TUNNEL=1
  apply_or_prompt DB_TUNNEL_HOSTNAME "Tunnel hostname (Cloudflare Access, e.g. db.example.com)" "" "$FLAG_TUNNEL_HOSTNAME"
  valid_tunnel_hostname "$DB_TUNNEL_HOSTNAME" \
    || error "Invalid tunnel hostname: $DB_TUNNEL_HOSTNAME (use the Access hostname, not an SSH alias)"
  apply_or_prompt DB_TUNNEL_PORT "Local tunnel port" "5432" "$FLAG_TUNNEL_PORT"
  valid_port "$DB_TUNNEL_PORT" || error "Invalid tunnel port: $DB_TUNNEL_PORT"
}

if [[ "$TEMPLATE" == "vite" ]]; then
  DB_PROVIDER="postgresql"
  apply_or_prompt APP_PORT "Frontend port" "5173" "$FLAG_APP_PORT"
  apply_or_prompt API_PORT "API port" "3001" "$FLAG_API_PORT"
  resolve_tunnel
  apply_or_prompt DATABASE_URL "DATABASE_URL" \
    "postgresql://postgres:password@127.0.0.1:${DB_TUNNEL_PORT:-5432}/${PROJECT_NAME}" "$FLAG_DATABASE_URL"
elif [[ "$TEMPLATE" == "nextjs" ]]; then
  apply_or_prompt APP_PORT "App port" "3000" "$FLAG_APP_PORT"

  if [[ -n "$FLAG_DB" ]]; then
    resolve_db "$FLAG_DB"
  elif [[ "$YES" -eq 1 ]]; then
    resolve_db "sqlite"
  else
    echo ""
    echo "  Choose database provider:"
    echo "  1) sqlite  — local file, no server required"
    echo "  2) postgres — requires a PostgreSQL server"
    echo ""
    prompt DB_CHOICE "Database" "1"
    resolve_db "$DB_CHOICE"
  fi

  if [[ "$DB_PROVIDER" == "postgresql" ]]; then
    resolve_tunnel
    DATABASE_URL="postgresql://postgres:password@127.0.0.1:${DB_TUNNEL_PORT:-5432}/${PROJECT_NAME}"
  elif [[ -n "$FLAG_TUNNEL" && "$FLAG_TUNNEL" =~ ^[Yy]$ ]]; then
    error "--tunnel needs PostgreSQL (--db postgres)"
  fi
  apply_or_prompt DATABASE_URL "DATABASE_URL" "$DATABASE_URL" "$FLAG_DATABASE_URL"
fi

if [[ "$TEMPLATE" == "cli" ]]; then
  resolve_deploy "none"
elif [[ -n "$FLAG_DEPLOY" ]]; then
  resolve_deploy "$FLAG_DEPLOY"
elif [[ "$YES" -eq 1 ]]; then
  resolve_deploy "docker-compose"
else
  echo ""
  echo "  Deploy scheme:"
  echo "  1) hostinger  — GHCR image + Hostinger VPS (Traefik labels)"
  echo "  2) docker     — Dokploy / Coolify / generic Compose host"
  echo "  3) none       — CI only, no Docker"
  echo ""
  prompt DEPLOY_CHOICE "Deploy scheme" "2"
  resolve_deploy "$DEPLOY_CHOICE"
fi

echo ""
if [[ -d "$WORKFLOWS_ROOT" ]]; then
  apply_yn INCLUDE_CICD "Include CI/CD workflows?" "Y" "$FLAG_CI"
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
    echo ""
    echo "  CI runner:"
    echo "  1) github       : GitHub-hosted runners (ubuntu-latest, uses Actions minutes)"
    echo "  2) self-hosted  : your own runner (private repos you control only)"
    echo ""
    prompt RUNNER_CHOICE "CI runner" "1"
    resolve_runner "$RUNNER_CHOICE"
  fi
fi

echo ""
apply_yn BUMP_DEPS "Bump dependencies to npm latest?" "Y" "$FLAG_BUMP"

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
elif [[ "$DEPLOY_SCHEME" == "hostinger" ]]; then
  mv "$TARGET_DIR/docker-compose.hostinger.yml" "$TARGET_DIR/docker-compose.yml"
  rm -f "$TARGET_DIR/docker-compose.dokploy.yml" "$TARGET_DIR/docker-compose.override.yml"
  chmod +x "$TARGET_DIR/docker/entrypoint.sh"
else
  mv "$TARGET_DIR/docker-compose.dokploy.yml" "$TARGET_DIR/docker-compose.yml"
  rm -f "$TARGET_DIR/docker-compose.hostinger.yml"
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
  "{{DATABASE_URL}}"  "$DATABASE_URL" \
  "{{APP_PORT}}"      "$APP_PORT" \
  "{{API_PORT}}"      "$API_PORT" \
  "{{DEPLOY_SCHEME}}" "$DEPLOY_SCHEME_LABEL" \
  "{{DB_TUNNEL_HOSTNAME}}" "$DB_TUNNEL_HOSTNAME" \
  "{{DB_TUNNEL_PORT}}" "$DB_TUNNEL_PORT"

# ── Drop what the chosen options do not use ──────────────────────────────────

if [[ "$TEMPLATE" != "cli" ]]; then
  FEATURES=()
  [[ "$DEPLOY_SCHEME" == "hostinger" ]] && FEATURES+=(hostinger)
  [[ "$DEPLOY_SCHEME" == "docker-compose" ]] && FEATURES+=(dokploy)
  [[ "$DEPLOY_SCHEME" != "none" ]] && FEATURES+=(docker)
  [[ "$USE_TUNNEL" -eq 1 ]] && FEATURES+=(tunnel)
  [[ "$DB_PROVIDER" == "sqlite" ]] && FEATURES+=(sqlite)
  [[ "$DB_PROVIDER" == "postgresql" ]] && FEATURES+=(postgres)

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

  if [[ "$TEMPLATE" == "nextjs" ]]; then
    if [[ "$DB_PROVIDER" == "sqlite" ]]; then
      mv "$TARGET_DIR/lib/prisma.sqlite.ts" "$TARGET_DIR/lib/prisma.ts"
      # @db.* native types are PostgreSQL-only; the SQLite provider rejects them.
      sed -i.bak -E 's/ @db\.[A-Za-z]+(\([0-9, ]*\))?//' "$TARGET_DIR/prisma/schema.prisma"
      rm -f "$TARGET_DIR/prisma/schema.prisma.bak"
      edit_package_json "$TARGET_DIR" \
        'delete p.dependencies["@prisma/adapter-pg"]; delete p.dependencies.pg; delete p.devDependencies["@types/pg"];'
    else
      rm -f "$TARGET_DIR/lib/prisma.sqlite.ts"
      edit_package_json "$TARGET_DIR" \
        'delete p.dependencies["@prisma/adapter-better-sqlite3"]; delete p.devDependencies["@types/better-sqlite3"];'
      if [[ "$DEPLOY_SCHEME" != "none" ]]; then
        sed -i.bak 's|\${DATABASE_URL:-file:/data/app.db}|\${DATABASE_URL}|' "$TARGET_DIR/docker-compose.yml"
        rm -f "$TARGET_DIR/docker-compose.yml.bak"
      fi
    fi
  fi

  check_leftovers "$TARGET_DIR" || error "Scaffold left references to options you did not choose (see above)"
fi

# ── CI/CD workflows ────────────────────────────────────────────────────────────

if [[ "$INCLUDE_CICD" =~ ^[Yy]$ ]]; then
  info "Copying CI/CD workflows ($WORKFLOW_TIER)"
  mkdir -p "$TARGET_DIR/.github/workflows"
  copy_rendered "$WORKFLOWS_ROOT/$WORKFLOW_TIER/ci.yml" "$TARGET_DIR/.github/workflows/ci.yml"
  copy_rendered "$WORKFLOWS_ROOT/dependabot.yml" "$TARGET_DIR/.github/dependabot.yml"

  if [[ "$WORKFLOW_TIER" == "docker-hostinger" ]]; then
    copy_rendered "$WORKFLOWS_ROOT/docker-hostinger/deploy.yml" "$TARGET_DIR/.github/workflows/deploy.yml"
    mkdir -p "$TARGET_DIR/.github/scripts"
    copy_rendered "$WORKFLOWS_ROOT/scripts/deploy-gate.sh" "$TARGET_DIR/.github/scripts/deploy-gate.sh"
    chmod +x "$TARGET_DIR/.github/scripts/deploy-gate.sh"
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

if [[ "$BUMP_DEPS" =~ ^[Yy]$ ]]; then
  info "Bumping dependencies to npm latest"
  if ( cd "$TARGET_DIR" && pnpm update --latest ); then
    if [[ "$TEMPLATE" != "cli" ]]; then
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
  echo "  3. Create the PostgreSQL database:"
  echo "       createdb ${PROJECT_NAME}"
  echo "  4. pnpm install"
  echo "  5. pnpm prisma:migrate  # commit the migration files"
  echo "  6. pnpm dev:all"
else
  echo "  1. cd ${REL_DIR}"
  echo "  2. Fill in .env.vars and .env.secrets, then pnpm env:merge"
  if [[ "$DB_PROVIDER" == "postgresql" ]]; then
    echo "  3. Create the PostgreSQL database:"
    echo "       createdb ${PROJECT_NAME}"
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
  echo "             Skip 'createdb': the database already exists behind ${DB_TUNNEL_HOSTNAME}."
fi

if [[ "$RUNNER" == "self-hosted" && "$INCLUDE_CICD" =~ ^[Yy]$ ]]; then
  echo ""
  echo "  Self-hosted runner: register one for this repo BEFORE the first push"
  echo "  (Settings > Actions > Runners, labels: ${SELF_HOSTED_RUNS_ON}), or jobs stay queued."
  echo "  Private repos you control only. Keep pull_request_target out of the workflows."
fi

if [[ "$DEPLOY_SCHEME" == "hostinger" ]]; then
  echo ""
  echo "  Docker: see docs/DOCKER.md"
  echo "  Hostinger: GitHub environment 'deploy' (HOSTINGER_*, TRAEFIK_*, app secrets),"
  echo "             VPS deploy key on the repo, docker login ghcr.io on the VPS"
elif [[ "$DEPLOY_SCHEME" == "docker-compose" ]]; then
  echo ""
  echo "  Docker: see docs/DOCKER.md"
  echo "  Dokploy/Coolify: point at this repo, compose path docker-compose.yml, port 8080"
fi
echo ""

# One-line machine-readable summary for agents and scripts.
node -e '
  const [dir, template, name, db, deploy, tunnel, host, ci] = process.argv.slice(1);
  console.log("scaffold-result: " + JSON.stringify({
    dir, template, name, db: db || null, deploy, tunnel: tunnel === "1" ? host : null, ci: ci === "Y",
  }));
' "$TARGET_DIR" "$TEMPLATE" "$PROJECT_NAME" "$DB_PROVIDER" "$DEPLOY_SCHEME" "$USE_TUNNEL" "$DB_TUNNEL_HOSTNAME" "$([[ "$INCLUDE_CICD" =~ ^[Yy]$ ]] && echo Y || echo n)"
