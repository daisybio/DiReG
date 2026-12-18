# DiReG – local installation with Docker

DiReG is an R/Shiny web app with two Python (FastAPI) helper services for literature-based Q&A. Everything runs in Docker:

| Service | Image | Port | Purpose |
|---|---|---|---|
| `shiny-service` | `direg:V0` | 3232 | The DiReG Shiny app |
| `rag-service` | `rag_repro:V0` | 8008 | RAG over a Chroma vector store of reprogramming papers |
| `paperqa-service` | `paperqa-endpoint:V0` | 5555 | PaperQA over a prebuilt index of the same papers |

## Requirements

- **Docker** (Docker Desktop, OrbStack, or Docker Engine on Linux) with at least 8 GB of memory, and Docker Compose: either the plugin (`docker compose`) or the standalone `docker-compose` (1.21 or newer)
- `git`, `curl`, `tar`
- **Disk space:** about 25 GB, plus up to 20 GB for reference genomes (images ~7 GB, data ~8.5 GB)
- **Time:** the downloads take minutes, but building the `direg` image takes 1–2 hours, mostly compiling R packages and MEME Suite.
  On ARM machines such as Apple Silicon Macs the image runs under amd64 emulation, so the build is slower there. It works without any extra setup.
- **Optional:** an **OpenAI API key** for the AI features (see [OpenAI API key](#openai-api-key))

## Quick start

```sh
git clone https://github.com/daisybio/DiReG
cd DiReG
cp direg.env.example direg.env
chmod 600 direg.env
nano direg.env          # set passwords, optional OpenAI key, genomes
./install_direg.sh
```

When the script finishes, open **http://localhost:3232** and log in with the accounts from `direg.env`.
Without a `direg.env` the installer uses the defaults from [Configuration](#configuration). Those are fine for a quick local test.

The script can be re-run safely. It skips everything that is already done, resumes interrupted downloads and uses the Docker build cache, so a failed run can simply be repeated.

## What the installer does

| Step | What happens | Skip with |
|---|---|---|
| 1 | Downloads the data from [Zenodo record 15458798](https://zenodo.org/records/15458798) (~8.4 GB), verifies MD5 checksums and extracts it | `--skip-zenodo` |
| 2 | Moves the data into place: `app/data/`, `services/paperqa/`, `services/RAG/` | `--skip-movefiles` |
| 3 | Downloads reference genomes for motif enrichment (AME) into `app/refGenome/` | `--skip-refgenome` |
| 4 | Creates the CollecTRI TF–target tables `app/data/ct_hs.tsv` and `ct_mm.tsv` from OmniPath (not part of the Zenodo data) | `--skip-collectri` |
| 5 | Builds the three Docker images (logs in `docker_build_logs/`) | `--skip-docker` |
| 6 | Creates the login database and encryption keys in `app/login/` | `--skip-auth` |
| 7 | ShinyProxy only: writes absolute paths into `application.yml` and creates the `direg-net` network | `--skip-config` |
| 8 | Starts the containers with `docker compose up -d` (or `docker-compose`) and waits until the app responds | `--skip-start` |

Further options: `--reset-auth` (recreate the login database), `--no-cache` (rebuild images from scratch), `--only-movefiles`, `--help`.
A log of each run is written to `direg_setup.log`.

The two download scripts also work on their own:

```sh
./download_zenodo_data.sh [OUTPUT_DIR] [chromadb|paperqa_data|direg_data ...]
./download_refGenomes.sh  app/refGenome [hg38 hg19 mm10 mm39 GRCh37 GRCh38 GRCm38 GRCm39]
```

## Configuration

The installer reads its settings from `direg.env` in the repository root. It is ignored by git, and [`direg.env.example`](direg.env.example) is the template.
The file is read by the shell, so put values containing special characters (`$`, `!`, quotes, spaces) in single quotes.
Variables set on the command line take precedence over the file, e.g. `GENOMES="hg38" ./install_direg.sh`.
To use a file in another location, set `DIREG_ENV_FILE=/path/to/file`.

| Variable | Default | Meaning |
|---|---|---|
| `OPENAI_FALLBACK_KEY` | placeholder | OpenAI key used when a user has not entered their own key in the app |
| `GENOMES` | `all` | Reference genomes to download, e.g. `"hg38 mm10"`. `all` downloads ~20 GB |
| `DEPLOYMENT` | `basic` | `basic` serves the app on port 3232. `shinyproxy` serves it on port 8080 at `/direg/` behind [ShinyProxy](https://www.shinyproxy.io/) |
| `REGULAR_USERNAME`, `REGULAR_PASSWORD`, `REGULAR_EMAIL` | `dummyUser`, `StrongPW!`, `user@example.com` | Regular login account |
| `ADMIN_USERNAME`, `ADMIN_PASSWORD`, `ADMIN_EMAIL` | `dummyAdmin`, `StrongPWAdmin`, `admin@example.com` | Admin login account |
| `DB_PASSPHRASE` | `alphaCentaury` | Passphrase that encrypts the login database |

**Change all credentials before making the app reachable by others**, because the defaults are public.
Keep `direg.env` readable only by you (`chmod 600`); the installer warns if other users can read it.
The installer passes the credentials to the login setup as environment variables, so they don't show up in the process list.

To change credentials or the OpenAI key later, edit `direg.env` and run:

```sh
./install_direg.sh --reset-auth --skip-zenodo --skip-refgenome --skip-docker
docker restart direg_service
```

Passwords are stored as bcrypt hashes in `app/login/database.sqlite`. Never commit `direg.env` or the files in `app/login/`.

## OpenAI API key

These features call the OpenAI API and need a valid key:

- the literature Q&A (PaperQA and RAG). Their prebuilt indexes use OpenAI embeddings, so another provider cannot simply be swapped in.
- the AI-assisted interpretation features in the app

Users can enter their own key in the app. Otherwise the fallback key from `OPENAI_FALLBACK_KEY` in `direg.env` is used. With the placeholder key the app runs normally, but these features return an authentication error.

## Reference genomes

AME (motif enrichment) needs the genome selected in the app as `app/refGenome/<name>.fa`.
If you choose a genome that has not been downloaded, AME reports a missing reference.
To add genomes later, run for example `./download_refGenomes.sh app/refGenome GRCh38`. The folder is mounted into the container, so no restart is needed.

## Everyday use

```sh
cd deployment/basic            # or deployment/shinyproxy
docker compose up -d           # start  (docker-compose up -d with the standalone tool)
docker compose down            # stop
docker logs -f direg_service   # app logs
```

After pulling new code, re-run `./install_direg.sh`. It skips the downloads, rebuilds only what changed and restarts the containers.

## Troubleshooting

- **"Cannot connect to the Docker daemon":** start Docker Desktop or OrbStack. If several Docker tools are installed, check `docker context ls` and switch with `docker context use <name>`.
- **The app crashes right after opening it:** run `docker logs direg_service`. Usually a data file is missing. Re-run the installer, which restores missing data.
- **AI features fail with an authentication error:** no valid OpenAI key is set (see [OpenAI API key](#openai-api-key)).
- **A download was interrupted or a checksum fails:** re-run the installer; downloads resume. On a checksum mismatch, delete the reported file in `zenodo_data/` first.
- **Compose v2 warns that `version` is obsolete:** harmless. The compose files keep `version: "2.4"` so they also work with `docker-compose` v1.
- **A port is already in use:** change the left-hand side of the `ports:` entry in `deployment/basic/docker-compose.yml`.
- **The build fails:** see `docker_build_logs/<image>_build.log`.

## Notes

- **CollecTRI tables:** `app/data_prep/processing_collectri.R` builds them with `OmnipathR`, which is not available for the R version in the image. The installer uses `app/data_prep/collectri_from_omnipath_web.py` instead, which applies the same processing to data from the OmniPath web service. OmniPath serves the current CollecTRI release, so the networks may differ slightly from the published version.
- **Pinned dependencies:** the Python services resolve their dependencies as of May 2025, when the PaperQA index and the Chroma store were built (`uv pip install --exclude-newer`). Newer `paper-qa` and LangChain releases are incompatible with the service code and the indexes.
- **ShinyProxy deployment** (`DEPLOYMENT=shinyproxy`): ShinyProxy starts one app container per user through the mounted Docker socket.
  The installer writes absolute host paths into `deployment/shinyproxy/application.yml`, because ShinyProxy passes them to the Docker daemon.
  It also writes the socket's group id to `deployment/shinyproxy/.env`.
  The basic and ShinyProxy deployments use the same container names, so the installer stops one before starting the other.
  ShinyProxy 3.2.6 or newer is required with current Docker Engine releases; 3.1.x cannot read their image metadata.
