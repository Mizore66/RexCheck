# Deploying RexCheck to AWS Lightsail

One Lightsail instance in Asia Pacific (Malaysia), `ap-southeast-5`, on the $12 plan (2 GB RAM, 2 vCPU). It runs the whole stack with docker compose: Caddy, Rails (Puma), Solid Queue, the Python ingestion worker, Postgres 16 and Redis. Cloudflare provides DNS and sits in front.

```
visitor ──▶ Cloudflare ──▶ static IP :443 ──▶ Caddy ──▶ web (Puma :3000)
                                                         jobs (Solid Queue)
             GeckoTerminal ◀── ingestion ──▶ Redis ◀──────┘   Postgres
```

| Path | What it is |
| --- | --- |
| `deploy/lightsail/tofu/` | OpenTofu: instance, static IP, firewall (22, 80, 443), SSH key pair |
| `deploy/lightsail/first-boot.sh` | Runs once on the new instance: swap, Docker, clone, systemd unit |
| `deploy/lightsail/compose.yaml` | Production stack, memory limits, volumes, restart policies |
| `deploy/lightsail/Caddyfile` | HTTPS and reverse proxy |
| `deploy/lightsail/.env.example` | The secrets the server needs |

## Before you start

On your own machine you need the [AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html), [OpenTofu](https://opentofu.org/docs/intro/install/) 1.6 or later, and a domain on Cloudflare.

1. **Enable the Malaysia region.** `ap-southeast-5` is opt-in. AWS console → account menu → *Account* → *AWS Regions* → enable *Asia Pacific (Malaysia)*. It can take a few minutes.
2. **AWS credentials.** Create an IAM user (or SSO role) that can manage Lightsail, then run `aws configure` locally. These credentials stay on your laptop; the server never needs them.
3. **Check the plan and image ids** for the region. The config assumes `small_3_0` ($12, 2 GB) and `ubuntu_24_04`:

   ```bash
   aws lightsail get-bundles --region ap-southeast-5 \
     --query "bundles[?supportedPlatforms[0]=='LINUX_UNIX'].[bundleId,price,ramSizeInGb,cpuCount]" --output table
   aws lightsail get-blueprints --region ap-southeast-5 \
     --query "blueprints[?platform=='LINUX_UNIX'].blueprintId" --output text
   ```

   If the ids differ, set `bundle_id` / `blueprint_id` in `terraform.tfvars` (step 2 below).
4. **An SSH key** just for this server:

   ```bash
   ssh-keygen -t ed25519 -f ~/.ssh/rexcheck_lightsail -C rexcheck-lightsail
   ```

## 1. Create the server (OpenTofu)

```bash
cd deploy/lightsail/tofu
cp terraform.tfvars.example terraform.tfvars   # optional: edit if any default is wrong
tofu init
tofu plan      # expect 5 to add
tofu apply
```

The outputs are the static IP and the SSH command. First boot takes 3 to 5 minutes; follow it with:

```bash
ssh -i ~/.ssh/rexcheck_lightsail ubuntu@STATIC_IP 'sudo tail -f /var/log/rexcheck-first-boot.log'
```

It ends with `first boot done`.

The state file `terraform.tfstate` is written next to the config and is gitignored. Keep a copy somewhere safe: without it, OpenTofu no longer knows these resources exist, and you would manage them from the console.

## 2. Point Cloudflare at the static IP

In the Cloudflare dashboard for your domain:

1. **DNS → Records → Add record**: type `A`, name `rexcheck` (or `@` for the bare domain), IPv4 address = the static IP, proxy status **Proxied** (orange cloud), TTL Auto.
2. **SSL/TLS → Overview**: set encryption mode to **Full (strict)**.

Do not use *Flexible*. Rails redirects plain HTTP to HTTPS, and Flexible talks HTTP to the server, so every request would loop.

Caddy gets a Let's Encrypt certificate over HTTP on port 80, which Cloudflare passes through even when proxied. If issuance fails (see `docker compose logs caddy`), set the record to **DNS only** (grey cloud), restart Caddy, and switch back to Proxied once the certificate is issued.

## 3. Add the secrets and start

```bash
ssh -i ~/.ssh/rexcheck_lightsail ubuntu@STATIC_IP
cd /opt/rexcheck/deploy/lightsail
cp .env.example .env && chmod 600 .env
openssl rand -hex 64   # paste as SECRET_KEY_BASE
openssl rand -hex 24   # paste as POSTGRES_PASSWORD
nano .env              # also set SITE_ADDRESS to the hostname from step 2, e.g. rexcheck.example.com
sudo systemctl start rexcheck
```

The first start builds both images on the box (about 10 minutes on 2 vCPU), runs `rails db:prepare` to create the database, then starts everything. `systemctl start` returns when compose has finished. Check it:

```bash
docker compose ps                 # web healthy, the rest Up
docker compose logs -f web jobs   # db:prepare output, then Puma and Solid Queue
curl -I https://rexcheck.example.com/up
```

The systemd unit starts the stack again after every reboot, and each container has `restart: unless-stopped`.

### Where each setting goes

Everything below lives in `deploy/lightsail/.env` on the server. Nothing secret goes in OpenTofu, git, or the Lightsail launch script.

| Root `.env.example` | Production |
| --- | --- |
| `SECRET_KEY_BASE` | `.env`, required. `openssl rand -hex 64`. |
| `DATABASE_PASSWORD` | `.env` as `POSTGRES_PASSWORD`, required. Compose gives it to Postgres and to Rails. |
| `DATABASE_HOST`, `DATABASE_USERNAME` | Fixed in `compose.yaml` (`db`, `rexcheck`). |
| `REDIS_URL` | Fixed in `compose.yaml` (`redis://redis:6379/0`). |
| `RAILS_ENV`, `RAILS_MAX_THREADS` | Fixed in `compose.yaml` (`production`, `5`). |
| `POLL_INTERVAL`, `NETWORKS`, `GECKO_API_BASE_URL` | `.env`, optional; defaults match the root example. |
| `DEXGUARD_USE_HEURISTIC_SCORE`, `REXCHECK_FRESHNESS_TTL_SECONDS` | `.env`, optional; defaults `false` and `180`. |
| `AWS_*` | Not used. Nothing stores files yet, so Active Storage uses local disk. |
| (new) `SITE_ADDRESS` | `.env`, required. The hostname Caddy serves. |
| (new) `SEED_DEMO_DATA` | Leave unset. `1` loads the synthetic demo pools into production. |

## Deploying a new version

```bash
ssh -i ~/.ssh/rexcheck_lightsail ubuntu@STATIC_IP
cd /opt/rexcheck && git pull
cd deploy/lightsail && docker compose up -d --build
```

`web` runs `rails db:prepare` on every start, so pending migrations run before Puma serves; `jobs` waits until `web` is healthy.

## Memory on the 2 GB plan

`compose.yaml` caps each container. Measured with this stack in Docker after 2,000 requests and about ten minutes of live GeckoTerminal ingestion:

| Container | Limit | Measured |
| --- | --- | --- |
| db (Postgres, `shared_buffers=96MB`) | 320 MB | 65 MB |
| redis (`maxmemory 128mb`) | 160 MB | 5 MB |
| web (Puma, 5 threads) | 448 MB | 138 MB |
| jobs (Solid Queue: 4 Ruby processes) | 512 MB | 310 MB |
| ingestion | 128 MB | 28 MB |
| caddy | 64 MB | 20 MB |
| **Total** | **1.6 GB** | **~570 MB** |

That leaves about 350 MB under the limits for Ubuntu and Docker, plus a 2 GB swap file for image builds and spikes. A container that passes its limit is restarted on its own. Watch it with `docker stats` and `free -m`. Move to the $24 plan (4 GB) if `free -m` shows swap in steady use or `docker inspect --format '{{.State.OOMKilled}}' rexcheck-jobs-1` turns `true`.

**Changing plans replaces the instance**, and Postgres lives on its disk. Back up first:

```bash
docker compose exec -T db pg_dump -U rexcheck -Fc rexcheck_production > rexcheck.dump
scp -i ~/.ssh/rexcheck_lightsail ubuntu@STATIC_IP:/opt/rexcheck/deploy/lightsail/rexcheck.dump .
```

Then set `bundle_id = "medium_3_0"` in `terraform.tfvars`, `tofu apply` (the static IP moves to the new instance, so DNS stays put), redo step 3, and restore with `docker compose exec -T db pg_restore -U rexcheck -d rexcheck_production --clean < rexcheck.dump`.

## Backups

Nothing is backed up automatically. Either turn on Lightsail automatic snapshots for the instance (console → instance → *Snapshots*; billed per GB), or run the `pg_dump` above from cron and copy the file off the box. Redis holds only the ingestion queue and cache, which refill within minutes.

## Without OpenTofu

The five resources can be made by hand in the Lightsail console: create an Ubuntu 24.04 instance in Kuala Lumpur on the $12 plan with your key pair, paste `first-boot.sh` into *Add launch script* (replace `${repo_url}` and `${repo_ref}` with the repo URL and `master`), attach a static IP under *Networking*, and in the instance's *Networking* tab leave only TCP 22, 80 and 443 open. Then continue from step 2.

## Tearing down

`tofu destroy` deletes the instance, static IP, key pair and firewall rules. Delete the Cloudflare record by hand.
