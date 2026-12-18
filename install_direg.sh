#!/bin/sh
# DiReG installer: downloads data, builds the Docker images, creates the login
# database and starts the app with Docker Compose.
#
# Run it from the root of a DiReG checkout (or anywhere: it then clones the
# repository into ./DiReG). It is safe to re-run; finished steps are skipped.
#
# Configuration: copy direg.env.example to direg.env and edit it (passwords,
# OpenAI key, genomes, deployment). Variables set on the command line take
# precedence over direg.env, e.g.  GENOMES="hg38 mm10" ./install_direg.sh
# See ./install_direg.sh --help and README.md.

set -u

# ---------------------------------------------------------------------------
# Configuration: command line environment > direg.env > defaults below
# ---------------------------------------------------------------------------
CONFIG_VARS="DIREG_REPO DB_PASSPHRASE REGULAR_USERNAME REGULAR_PASSWORD REGULAR_EMAIL
ADMIN_USERNAME ADMIN_PASSWORD ADMIN_EMAIL OPENAI_FALLBACK_KEY GENOMES DEPLOYMENT"

SCRIPT_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
ENV_FILE="${DIREG_ENV_FILE:-$SCRIPT_DIR/direg.env}"
ENV_FILE_LOADED=false
if [ -f "$ENV_FILE" ]; then
  # remember variables already set in the environment, so they win over the file
  for v in $CONFIG_VARS; do
    eval "_preset_$v=\${$v+set}"
    eval "_preval_$v=\${$v-}"
  done
  # shellcheck disable=SC1090
  . "$ENV_FILE"
  for v in $CONFIG_VARS; do
    if [ "$(eval "echo \${_preset_$v}")" = set ]; then eval "$v=\$_preval_$v"; fi
  done
  ENV_FILE_LOADED=true
fi

DIREG_REPO="${DIREG_REPO:-https://github.com/daisybio/DiReG.git}"

# Login database (shinymanager). Change these for anything but local testing.
DB_PASSPHRASE="${DB_PASSPHRASE:-alphaCentaury}"
REGULAR_USERNAME="${REGULAR_USERNAME:-dummyUser}"
REGULAR_PASSWORD="${REGULAR_PASSWORD:-StrongPW!}"
REGULAR_EMAIL="${REGULAR_EMAIL:-user@example.com}"
ADMIN_USERNAME="${ADMIN_USERNAME:-dummyAdmin}"
ADMIN_PASSWORD="${ADMIN_PASSWORD:-StrongPWAdmin}"
ADMIN_EMAIL="${ADMIN_EMAIL:-admin@example.com}"
# OpenAI key used when a user has not entered their own key in the app.
# The placeholder keeps the app working, but AI features will fail until a
# real key is used.
OPENAI_FALLBACK_KEY="${OPENAI_FALLBACK_KEY:-sk-YOUR_FALLBACK_KEY_HERE}"

# Reference genomes for AME: "all" or a subset of
# hg38 hg19 mm10 mm39 GRCh37 GRCh38 GRCm38 GRCm39
GENOMES="${GENOMES:-all}"

# basic: app on http://localhost:3232 | shinyproxy: http://localhost:8080/direg/
DEPLOYMENT="${DEPLOYMENT:-basic}"

LOG_FILE="direg_setup.log"

# ---------------------------------------------------------------------------
# Command line options
# ---------------------------------------------------------------------------
RUN_REFGENOME=true
RUN_ZENODO=true
RUN_MOVEFILES=true
RUN_COLLECTRI=true
RUN_DOCKER=true
RUN_AUTH=true
RUN_CONFIG=true
RUN_START=true
RESET_AUTH=false
NO_CACHE=""

usage() {
  cat <<EOF
Usage: $0 [options]

Steps (all run by default; finished steps are skipped automatically):
  1. download Zenodo data          --skip-zenodo
  2. move data into place          --skip-movefiles
  3. download reference genomes    --skip-refgenome
  4. create CollecTRI tables       --skip-collectri
  5. build Docker images           --skip-docker
  6. create login database         --skip-auth
  7. deployment configuration      --skip-config
  8. start the app                 --skip-start

Other options:
  --only-movefiles   only run step 2
  --reset-auth       recreate the login database even if it exists
  --no-cache         build Docker images without cache
  --skip-clone       accepted for compatibility (cloning only happens when
                     the script is not run from a DiReG checkout)
  --help             show this help

Configuration is read from direg.env (copy direg.env.example); variables
set on the command line take precedence. DIREG_ENV_FILE=/path/to/file
selects a different file.

Variables (defaults in brackets):
  OPENAI_FALLBACK_KEY  OpenAI key used when users have not entered their own
  GENOMES              reference genomes to download [all], e.g. "hg38 mm10"
  DEPLOYMENT           basic (port 3232) or shinyproxy (port 8080) [basic]
  DB_PASSPHRASE, REGULAR_USERNAME, REGULAR_PASSWORD, REGULAR_EMAIL,
  ADMIN_USERNAME, ADMIN_PASSWORD, ADMIN_EMAIL   login database settings
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --skip-clone) ;;
    --skip-refgenome) RUN_REFGENOME=false ;;
    --skip-zenodo) RUN_ZENODO=false ;;
    --skip-movefiles) RUN_MOVEFILES=false ;;
    --skip-collectri) RUN_COLLECTRI=false ;;
    --skip-docker) RUN_DOCKER=false ;;
    --skip-auth) RUN_AUTH=false ;;
    --skip-config) RUN_CONFIG=false ;;
    --skip-start) RUN_START=false ;;
    --only-movefiles)
      RUN_REFGENOME=false; RUN_ZENODO=false; RUN_COLLECTRI=false; RUN_DOCKER=false
      RUN_AUTH=false; RUN_CONFIG=false; RUN_START=false; RUN_MOVEFILES=true ;;
    --reset-auth) RESET_AUTH=true ;;
    --no-cache) NO_CACHE="--no-cache" ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown option: $1"; echo "Use --help for available options"; exit 1 ;;
  esac
  shift
done

case "$DEPLOYMENT" in
  basic|shinyproxy) ;;
  *) echo "DEPLOYMENT must be 'basic' or 'shinyproxy' (got '$DEPLOYMENT')"; exit 1 ;;
esac

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
log_message() { echo "$(date +"%Y-%m-%d %H:%M:%S") - $1" | tee -a "$LOG_FILE"; }
die() {
  echo "$(date +"%Y-%m-%d %H:%M:%S") - ERROR: $1" | tee -a "$LOG_FILE"
  echo "Check $LOG_FILE for details."
  exit 1
}

# portable in-place sed (GNU and BSD/macOS)
sed_inplace() {
  expr="$1"; file="$2"
  # write back with cat (not mv) so the file keeps its permissions
  sed "$expr" "$file" > "$file.tmp" && cat "$file.tmp" > "$file" && rm -f "$file.tmp"
}

# move SOURCE into DEST_DIR unless DEST_DIR already contains it
move_into() {
  src="$1"; dest_dir="$2"
  target="$dest_dir/$(basename "$src")"
  if [ -e "$target" ]; then
    log_message "  $target already present"
  elif [ -e "$src" ]; then
    mkdir -p "$dest_dir" || die "Failed to create $dest_dir"
    mv "$src" "$dest_dir/" || die "Failed to move $src to $dest_dir"
    log_message "  moved $(basename "$src") -> $dest_dir/"
  else
    die "Expected $src (from the Zenodo download) but it does not exist"
  fi
}

# ---------------------------------------------------------------------------
# Step 0: locate (or clone) the repository and check prerequisites
# ---------------------------------------------------------------------------
if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/app/dockerfile" ]; then
  cd "$SCRIPT_DIR" || exit 1
elif [ ! -f "app/dockerfile" ]; then
  echo "Not inside a DiReG checkout, cloning $DIREG_REPO into ./DiReG"
  git clone "$DIREG_REPO" DiReG || { echo "ERROR: git clone failed"; exit 1; }
  cd DiReG || exit 1
fi
ABSOLUTE_PATH=$(pwd)

echo "DiReG Setup Log - $(date)" > "$LOG_FILE"
log_message "Setting up DiReG in $ABSOLUTE_PATH"
if $ENV_FILE_LOADED; then
  log_message "Configuration loaded from $ENV_FILE"
  if [ -n "$(find "$ENV_FILE" -perm -004 2>/dev/null)" ]; then
    log_message "WARNING: $ENV_FILE is readable by all users; run: chmod 600 $ENV_FILE"
  fi
else
  log_message "No direg.env found, using defaults (see direg.env.example)"
fi

for tool in docker curl tar; do
  command -v "$tool" >/dev/null 2>&1 || die "'$tool' is required but not installed"
done
docker info >/dev/null 2>&1 || die "Cannot connect to the Docker daemon. Start Docker (Docker Desktop, OrbStack, ...) or check 'docker context ls'."
# Docker Compose: the v2 plugin ("docker compose") or the standalone
# "docker-compose" (v2, or v1 >= 1.21 for compose file format 2.4)
if docker compose version >/dev/null 2>&1; then
  COMPOSE="docker compose"
elif command -v docker-compose >/dev/null 2>&1; then
  COMPOSE="docker-compose"
  compose_version=$(docker-compose version --short 2>/dev/null | sed 's/^v//')
  compose_major=$(echo "$compose_version" | cut -d. -f1)
  compose_minor=$(echo "$compose_version" | cut -d. -f2)
  if [ "${compose_major:-0}" -lt 1 ] || { [ "${compose_major:-0}" -eq 1 ] && [ "${compose_minor:-0}" -lt 21 ]; }; then
    die "docker-compose $compose_version is too old (1.21 or newer required). Install the Docker Compose plugin (package docker-compose-plugin)."
  fi
else
  die "Docker Compose is required: install the Docker Compose plugin ('docker compose') or docker-compose"
fi
log_message "Using '$COMPOSE' ($($COMPOSE version --short 2>/dev/null))"

# ---------------------------------------------------------------------------
# Step 1: download Zenodo data (only the parts that are still missing)
# ---------------------------------------------------------------------------
if $RUN_ZENODO; then
  NEEDED=""
  [ -d services/RAG/chromadb_w_openaiembedding_semantic_chuncking ] || NEEDED="$NEEDED chromadb"
  [ -d services/paperqa/all_free_pdfs_index ] || NEEDED="$NEEDED paperqa_data"
  [ -f app/data/gtexTPM.rds ] || NEEDED="$NEEDED direg_data"
  if [ -z "$NEEDED" ]; then
    log_message "Step 1: Zenodo data already in place, skipping download"
  else
    log_message "Step 1: downloading Zenodo data:$NEEDED (up to ~8.4 GB)"
    # shellcheck disable=SC2086
    sh ./download_zenodo_data.sh zenodo_data $NEEDED || die "Zenodo download failed (re-run to resume)"
  fi
else
  log_message "Step 1: skipped (--skip-zenodo)"
fi

# ---------------------------------------------------------------------------
# Step 2: move the extracted data to where the images/containers expect it
# ---------------------------------------------------------------------------
if $RUN_MOVEFILES; then
  log_message "Step 2: moving data into place"
  mkdir -p app/data app/login app/refGenome
  if [ -d zenodo_data ]; then
    [ -e zenodo_data/chromadb_w_openaiembedding_semantic_chuncking ] && \
      move_into zenodo_data/chromadb_w_openaiembedding_semantic_chuncking services/RAG
    [ -e zenodo_data/all_free_pdfs_index ] && move_into zenodo_data/all_free_pdfs_index services/paperqa
    [ -e zenodo_data/free_reprogramming_pdfs ] && move_into zenodo_data/free_reprogramming_pdfs services/paperqa
    if [ -d zenodo_data/data ]; then
      cp -R zenodo_data/data/. app/data/ || die "Failed to copy zenodo_data/data to app/data"
      rm -rf zenodo_data/data
      log_message "  copied data files -> app/data/"
    fi
    # only hidden marker files left? then clean up
    leftover=false
    for f in zenodo_data/*; do [ -e "$f" ] && leftover=true; done
    if ! $leftover; then
      rm -rf zenodo_data
    else
      log_message "  zenodo_data/ is not empty after moving; please check its contents"
    fi
  fi
  [ -d services/RAG/chromadb_w_openaiembedding_semantic_chuncking ] || die "services/RAG/chromadb_w_openaiembedding_semantic_chuncking is missing"
  [ -d services/paperqa/all_free_pdfs_index ] || die "services/paperqa/all_free_pdfs_index is missing"
  [ -f app/data/gtexTPM.rds ] || die "app/data is incomplete (gtexTPM.rds missing)"
else
  log_message "Step 2: skipped"
fi

# ---------------------------------------------------------------------------
# Step 3: reference genomes for AME
# ---------------------------------------------------------------------------
if $RUN_REFGENOME; then
  [ "$GENOMES" = "all" ] && GENOME_ARGS="" || GENOME_ARGS="$GENOMES"
  log_message "Step 3: reference genomes (${GENOMES}); existing genomes are skipped"
  # shellcheck disable=SC2086
  sh ./download_refGenomes.sh app/refGenome $GENOME_ARGS || die "Reference genome download failed (re-run to resume)"
else
  log_message "Step 3: skipped (--skip-refgenome)"
fi

# ---------------------------------------------------------------------------
# Step 4: CollecTRI tables (app/data/ct_hs.tsv, ct_mm.tsv; not on Zenodo)
# ---------------------------------------------------------------------------
if $RUN_COLLECTRI; then
  if [ -s app/data/ct_hs.tsv ] && [ -s app/data/ct_mm.tsv ]; then
    log_message "Step 4: CollecTRI tables already exist, skipping"
  else
    log_message "Step 4: creating CollecTRI tables from OmniPath"
    docker run --rm \
      -v "$ABSOLUTE_PATH/app/data_prep:/scripts:ro" \
      -v "$ABSOLUTE_PATH/app/data:/out" \
      python:3.11-slim python /scripts/collectri_from_omnipath_web.py /out >> "$LOG_FILE" 2>&1 \
      || die "Creating the CollecTRI tables failed"
  fi
else
  log_message "Step 4: skipped (--skip-collectri)"
fi

# ---------------------------------------------------------------------------
# Step 5: build Docker images
# ---------------------------------------------------------------------------
build_image() {
  tag="$1"; dir="$2"; dockerfile="$3"; logname="$4"
  log_message "  building $tag (log: docker_build_logs/$logname)"
  # shellcheck disable=SC2086
  docker build $NO_CACHE -f "$dir/$dockerfile" -t "$tag" "$dir" \
    > "docker_build_logs/$logname" 2>&1 \
    || die "Failed to build $tag. See docker_build_logs/$logname"
}

if $RUN_DOCKER; then
  log_message "Step 5: building Docker images (the direg image can take 1-2 h, longer on ARM)"
  mkdir -p docker_build_logs
  build_image paperqa-endpoint:V0 services/paperqa Dockerfile paperqa_build.log
  build_image rag_repro:V0 services/RAG Dockerfile rag_build.log
  build_image direg:V0 app dockerfile direg_build.log
else
  log_message "Step 5: skipped (--skip-docker)"
fi

# ---------------------------------------------------------------------------
# Step 6: login database and encryption keys (runs inside the direg image)
# ---------------------------------------------------------------------------
if $RUN_AUTH; then
  if [ -f app/login/database.sqlite ] && ! $RESET_AUTH; then
    log_message "Step 6: app/login/database.sqlite exists, keeping it (use --reset-auth to recreate)"
  else
    log_message "Step 6: creating login database in app/login"
    docker image inspect direg:V0 >/dev/null 2>&1 || die "Image direg:V0 not found; run without --skip-docker first"
    mkdir -p app/login
    cp setup_auth.R app/login/ || die "Failed to copy setup_auth.R"
    rm -f app/login/database.sqlite
    # credentials are passed as environment variables (not command line
    # arguments), so they do not show up in the host's process list
    export DB_PASSPHRASE REGULAR_USERNAME REGULAR_PASSWORD REGULAR_EMAIL \
      ADMIN_USERNAME ADMIN_PASSWORD ADMIN_EMAIL OPENAI_FALLBACK_KEY
    docker run --rm --platform linux/amd64 \
      -v "$ABSOLUTE_PATH/app/login:/login" -w /login \
      -e DB_PASSPHRASE -e REGULAR_USERNAME -e REGULAR_PASSWORD -e REGULAR_EMAIL \
      -e ADMIN_USERNAME -e ADMIN_PASSWORD -e ADMIN_EMAIL -e OPENAI_FALLBACK_KEY \
      direg:V0 Rscript setup_auth.R >> "$LOG_FILE" 2>&1 \
      || die "Authentication setup failed"
    [ -f app/login/database.sqlite ] || die "Authentication setup did not create app/login/database.sqlite"
  fi
else
  log_message "Step 6: skipped (--skip-auth)"
fi

# ---------------------------------------------------------------------------
# Step 7: deployment configuration
# ---------------------------------------------------------------------------
if ! $RUN_CONFIG; then
  log_message "Step 7: skipped (--skip-config)"
elif [ "$DEPLOYMENT" = "shinyproxy" ]; then
  log_message "Step 7: configuring ShinyProxy (absolute paths in application.yml, network direg-net)"
  YML=deployment/shinyproxy/application.yml
  [ -f "$YML.bak" ] || cp "$YML" "$YML.bak"
  for d in login data refGenome; do
    sed_inplace "s|\"../../app/$d:/srv/shiny-server/$d\"|\"$ABSOLUTE_PATH/app/$d:/srv/shiny-server/$d\"|g" "$YML"
  done
  # ShinyProxy needs access to the Docker socket: find the group that owns it
  # (as seen from inside a container) and pass it to compose via .env
  DOCKER_GID=$(docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \
    python:3.11-slim stat -c %g /var/run/docker.sock 2>/dev/null) \
    || die "Could not determine the group id of /var/run/docker.sock"
  echo "DOCKER_GID=$DOCKER_GID" > deployment/shinyproxy/.env
  log_message "  docker socket group id: $DOCKER_GID (written to deployment/shinyproxy/.env)"
  docker network inspect direg-net >/dev/null 2>&1 || docker network create direg-net >> "$LOG_FILE" 2>&1 \
    || die "Failed to create Docker network direg-net"
else
  log_message "Step 7: nothing to configure for DEPLOYMENT=$DEPLOYMENT"
fi

# ---------------------------------------------------------------------------
# Step 8: start
# ---------------------------------------------------------------------------
if [ "$DEPLOYMENT" = "shinyproxy" ]; then
  URL="http://localhost:8080/direg/"
  OTHER_DEPLOYMENT=basic
else
  URL="http://localhost:3232"
  OTHER_DEPLOYMENT=shinyproxy
fi

if $RUN_START; then
  log_message "Step 8: starting DiReG (deployment/$DEPLOYMENT)"
  # both deployments use the same container names: stop the other one if it runs
  # shellcheck disable=SC2086  # $COMPOSE is "docker compose" or "docker-compose"
  (cd "deployment/$OTHER_DEPLOYMENT" && $COMPOSE down) >> "$LOG_FILE" 2>&1 || true
  # shellcheck disable=SC2086
  (cd "deployment/$DEPLOYMENT" && $COMPOSE up -d) >> "$LOG_FILE" 2>&1 || die "$COMPOSE up failed"
  log_message "Waiting for the app to respond..."
  i=0
  until curl -fs -o /dev/null "$URL"; do
    i=$((i + 1))
    [ $i -ge 60 ] && { log_message "App did not respond within 5 minutes; check 'docker logs direg_service'"; break; }
    sleep 5
  done
  log_message "DiReG is running at $URL"
  log_message "Stop it with: (cd deployment/$DEPLOYMENT && $COMPOSE down)"
else
  log_message "Step 8: skipped. Start manually with: (cd deployment/$DEPLOYMENT && $COMPOSE up -d), then open $URL"
fi
