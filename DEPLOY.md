# Deploying RexCheck to AWS Lightsail

One Lightsail instance on the $12 plan (2 GB RAM, 2 vCPU). It runs the whole stack with docker compose: Caddy, Rails (Puma), Solid Queue, the Python ingestion worker, Postgres 16 and Redis. Cloudflare provides DNS and sits in front.

```
visitor ──▶ Cloudflare ──▶ static IP :443 ──▶ Caddy ──▶ web (Puma :3000)
                                                         jobs (Solid Queue)
             GeckoTerminal ◀── ingestion ──▶ Redis ◀──────┘   Postgres
```

| Path | What it is |
| --- | --- |
| `deploy/lightsail/tofu/` | OpenTofu: instance, static IP, firewall (22, 80, 443), optional key pair |
| `deploy/lightsail/tofu/imports.tf` | Adopts the server that already exists |
| `deploy/lightsail/first-boot.sh` | Server setup: swap, Docker, clone, systemd units |
| `deploy/lightsail/autodeploy.sh` | Deploys each new `master` commit once CI passed ([Deploying a new version](#deploying-a-new-version)) |
| `deploy/lightsail/systemd/` | The auto-deploy service and its two-minute timer |
| `deploy/lightsail/compose.yaml` | Production stack, memory limits, volumes, restart policies |
| `deploy/lightsail/Caddyfile` | HTTPS and reverse proxy |
| `deploy/lightsail/.env.example` | The secrets the server needs |

There are two paths:

- **[Existing server](#existing-server)**: what runs now. These were created through the AWS API in `ap-southeast-1` (Singapore), because Malaysia is not enabled for the account yet: instance `rexcheck`, static IP `rexcheck-ip` = `52.76.145.156`, and ports 22/80/443. OpenTofu adopts them.
- **[Fresh build](#fresh-build)**: a new server from nothing, e.g. in Malaysia (`ap-southeast-5`) once that region is enabled.

## Existing server

### 1. Log in

Either:

- **Browser:** Lightsail console → instance `rexcheck` → *Connect using SSH*.
- **Terminal:** Lightsail console → *Account* → *SSH keys* → *Default keys* → download the key for Singapore. Then:

  ```bash
  mv ~/Downloads/LightsailDefaultKey-ap-southeast-1.pem ~/.ssh/
  chmod 600 ~/.ssh/LightsailDefaultKey-ap-southeast-1.pem
  ssh -i ~/.ssh/LightsailDefaultKey-ap-southeast-1.pem ubuntu@52.76.145.156
  ```

### 2. Run the first-boot steps by hand

If the instance was created without a launch script, run it once. PR #7 is merged, so use `master`. The script falls back to the public repo's `master` when its two placeholders are left as they are, which also makes it safe to paste whole into Lightsail's launch-script box.

```bash
sudo git clone --branch master https://github.com/Mizore66/RexCheck.git /opt/rexcheck
sudo bash /opt/rexcheck/deploy/lightsail/first-boot.sh
```

The script adds 2 GB of swap and installs Docker and the compose plugin. It finds the clone already in place, gives it to `ubuntu`, installs `rexcheck.service`, and turns on auto-deploy ([Deploying a new version](#deploying-a-new-version)). It ends with `first boot done`, and its log is in `/var/log/rexcheck-first-boot.log`.

**Log out and back in** (or close and reopen the browser SSH) so `ubuntu` can use Docker without `sudo`.

### 3. Add the secrets

On the server:

```bash
cd /opt/rexcheck/deploy/lightsail
cp .env.example .env && chmod 600 .env
openssl rand -hex 64   # paste as SECRET_KEY_BASE
openssl rand -hex 24   # paste as POSTGRES_PASSWORD
nano .env              # set SITE_ADDRESS=http://52.76.145.156 for now
```

Or fill in a copy on your own machine and send it with `scp -i ~/.ssh/LightsailDefaultKey-ap-southeast-1.pem .env ubuntu@52.76.145.156:/opt/rexcheck/deploy/lightsail/.env`, then `chmod 600` it on the server.

With `SITE_ADDRESS=http://52.76.145.156`, Caddy serves plain HTTP on the IP and asks for no certificate, so you can check everything before DNS exists. [Where each setting goes](#where-each-setting-goes) lists every value.

### 4. Start and check it on the IP

```bash
sudo systemctl start rexcheck     # builds both images (~10 min on 2 vCPU), db:prepare, starts all
docker compose ps                 # web healthy, the rest Up
docker compose logs -f web jobs   # db:prepare output, then Puma and Solid Queue
```

From your own machine:

```bash
curl -i http://52.76.145.156/up                              # 200
curl -s http://52.76.145.156/api/v1/mcp/list_tokens | head   # fills within a minute or two
```

Open http://52.76.145.156 in a browser for the dashboard. Pools appear once the ingestion worker's first cycle has gone through Solid Queue, usually within two minutes.

### 5. Switch to the domain

1. Add the Cloudflare record (see [Cloudflare](#cloudflare)).
2. On the server, set `SITE_ADDRESS=rexcheck.example.com` in `.env` (your real hostname, no `http://`), then:

   ```bash
   cd /opt/rexcheck/deploy/lightsail && docker compose up -d   # recreates caddy only
   docker compose logs -f caddy                                 # "certificate obtained successfully"
   ```

3. `curl -I https://rexcheck.example.com/up` returns 200.

### 6. Bring the resources under OpenTofu

Do this on your own machine, not the server. You need OpenTofu 1.7 or later and AWS credentials that can manage Lightsail (`aws configure`). The defaults in `variables.tf` already describe the existing server, so there is no `terraform.tfvars` to write.

```bash
cd deploy/lightsail/tofu
tofu init
tofu plan
```

**Read the plan before applying.** It must say:

```
Plan: 3 to import, 1 to add, 0 to change, 0 to destroy.
```

- **3 to import:** the instance, the static IP and the attachment (`imports.tf`).
- **1 to add:** the firewall. The AWS provider cannot import Lightsail public ports, so OpenTofu "creates" them. In practice it writes the same rules over the existing ones: tcp 22, 80 and 443 from `0.0.0.0/0`, plus `::/0` on a dualstack instance.

If the plan shows anything to change or destroy, stop and do not apply. Compare the plan against `aws lightsail get-instance --instance-name rexcheck --region ap-southeast-1`. The likely cause is `ip_address_type`. If the instance is `ipv4`, add `ip_address_type = "ipv4"` to a `terraform.tfvars` file and plan again.

When the plan is right:

```bash
tofu apply
tofu plan    # now: No changes.
```

After that, `imports.tf` does nothing and can stay.

### Keeping the state file safe

`tofu apply` writes `deploy/lightsail/tofu/terraform.tfstate`. It is gitignored, so never force it into git.

- **What it is:** the only record OpenTofu has of what it manages. If you lose it, you have to run the imports again. It holds resource ids and IPs, no passwords or private keys.
- **Backing it up:** after every apply, copy it somewhere private and backed up, such as a password manager attachment or a private S3 bucket. Run `tofu state pull > rexcheck.tfstate.backup`, then copy that file there.
- **Shared state:** if more than one person will run `tofu`, move the state to an S3 backend (with versioning on) instead of passing the file around.

## Fresh build

For a new server, for example in Malaysia:

1. Enable the region if it is opt-in. `ap-southeast-5` is: go to the AWS console → account menu → *Account* → *AWS Regions*.
2. Check the plan and image ids exist there:

   ```bash
   aws lightsail get-bundles --region ap-southeast-5 \
     --query "bundles[?supportedPlatforms[0]=='LINUX_UNIX'].[bundleId,price,ramSizeInGb,cpuCount]" --output table
   aws lightsail get-blueprints --region ap-southeast-5 \
     --query "blueprints[?platform=='LINUX_UNIX'].blueprintId" --output text
   ```

3. Make a key with `ssh-keygen -t ed25519 -f ~/.ssh/rexcheck_lightsail -C rexcheck-lightsail`.
4. In `deploy/lightsail/tofu/terraform.tfvars` (start from `terraform.tfvars.example`):

   ```hcl
   adopt_existing      = false
   region              = "ap-southeast-5"
   availability_zone   = "ap-southeast-5a"
   ssh_public_key_path = "~/.ssh/rexcheck_lightsail.pub"
   ```

   Use a separate working directory or state from the existing server's. Otherwise OpenTofu treats this as replacing it.
5. Run `tofu init && tofu plan` (expect 5 to add), then `tofu apply`. First boot runs `first-boot.sh` on its own; follow it with `ssh -i ~/.ssh/rexcheck_lightsail ubuntu@NEW_IP 'sudo tail -f /var/log/rexcheck-first-boot.log'`.
6. Continue from [step 3 of the existing server](#3-add-the-secrets), using the new IP.

## Cloudflare

In the Cloudflare dashboard for your domain:

1. **DNS → Records → Add record**: type `A`, name `rexcheck` (or `@` for the bare domain), IPv4 address `52.76.145.156`, proxy status **Proxied** (orange cloud), TTL Auto.
2. **SSL/TLS → Overview**: set encryption mode to **Full (strict)**.

Do not use *Flexible*. Rails sends HSTS and expects HTTPS, and Flexible talks to the server over HTTP.

Caddy gets a Let's Encrypt certificate over HTTP on port 80, which Cloudflare passes through even when the record is proxied. If issuance fails (see `docker compose logs caddy`), set the record to **DNS only** (grey cloud), run `docker compose restart caddy`, and switch back to Proxied once the certificate is issued.

## Where each setting goes

Everything below lives in `deploy/lightsail/.env` on the server. Nothing secret goes in OpenTofu, git, or a Lightsail launch script.

| Root `.env.example` | Production |
| --- | --- |
| `SECRET_KEY_BASE` | `.env`, required. `openssl rand -hex 64`. |
| `DATABASE_PASSWORD` | `.env` as `POSTGRES_PASSWORD`, required. Compose gives it to Postgres and to Rails. |
| `DATABASE_HOST`, `DATABASE_USERNAME` | Fixed in `compose.yaml` (`db`, `rexcheck`). |
| `REDIS_URL` | Fixed in `compose.yaml` (`redis://redis:6379/0`). |
| `RAILS_ENV`, `RAILS_MAX_THREADS` | Fixed in `compose.yaml` (`production`, `5`). |
| `GECKO_CALLS_PER_MINUTE`, `DISCOVERY_INTERVAL_SECONDS`, `MAX_TRACKED_POOLS`, `NETWORKS`, `GECKO_API_BASE_URL` | `.env`, optional; defaults match the root example. `POLL_INTERVAL` is no longer used. |
| `DEXGUARD_USE_HEURISTIC_SCORE`, `REXCHECK_FRESHNESS_TTL_SECONDS` | `.env`, optional; defaults `false` and `180`. |
| `AWS_*` | Not used. Nothing stores files yet, so Active Storage uses local disk. |
| (new) `SITE_ADDRESS` | `.env`, required. `http://52.76.145.156` before DNS, then the hostname. |
| (new) `SEED_DEMO_DATA` | Leave unset. `1` loads the synthetic demo pools into production. |

## Deploying a new version

Merging to `master` deploys it. Nothing needs a key or a token:

1. GitHub Actions runs the CI workflow (`.github/workflows/ci.yml`) on the push to `master`: Rails, Python, MCP and Playwright tests.
2. On the server, `rexcheck-autodeploy.timer` runs `deploy/lightsail/autodeploy.sh` two minutes after each run ends. It fetches `origin/master` and, when that commit has not been deployed yet, asks the public GitHub API whether CI passed on it.
   - CI still running or not started: it waits and asks again next run.
   - CI failed: that commit is never deployed. The next commit is considered as usual.
   - CI passed: it checks the commit out, runs `docker compose up -d --build --remove-orphans --wait`, then checks `/up` through Caddy.
3. If the containers do not come up healthy or `/up` does not answer 200 within about 2.5 minutes, the commit is marked failed and the last good commit is checked out and started again. A failed commit is not retried; push a fix or revert, and that commit deploys.

`web` runs `rails db:prepare` on every start, so migrations run before Puma serves. A rollback does not undo migrations, so keep migrations additive, as they are now.

The updater only reads `SITE_ADDRESS` from `deploy/lightsail/.env`, to send the health check to the right host. It never changes that file (git leaves ignored files alone, and nothing runs `git clean`). Git runs as `ubuntu`, the checkout's owner; docker runs as root. Runs never overlap (`flock`), and a run is skipped while `rexcheck.service` is still starting the stack at boot.

Useful commands on the server:

```bash
journalctl -u rexcheck-autodeploy -f          # what it did and why
systemctl list-timers rexcheck-autodeploy     # when it runs next
cat /var/lib/rexcheck/deployed                # commit running now
cat /var/lib/rexcheck/failed                  # last commit that failed to deploy, if any
sudo rm /var/lib/rexcheck/failed              # retry that commit on the next run
sudo systemctl start rexcheck-autodeploy      # run it now
sudo systemctl disable --now rexcheck-autodeploy.timer   # pause auto-deploy
```

The GitHub API allows 60 unauthenticated requests an hour per IP. The updater asks only while a new commit is waiting, at most 30 times an hour; if GitHub refuses (403 or 429), it logs it and asks again next run.

A server set up before this existed gets it by running step 5 of `first-boot.sh` by hand: `sudo apt-get install -y jq`, then copy the two files in `deploy/lightsail/systemd/` to `/etc/systemd/system/` and run `sudo systemctl daemon-reload && sudo systemctl enable --now rexcheck-autodeploy.timer`. If the checkout is still on a PR branch, the first deploy switches it to `master`.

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
scp -i ~/.ssh/LightsailDefaultKey-ap-southeast-1.pem ubuntu@52.76.145.156:/opt/rexcheck/deploy/lightsail/rexcheck.dump .
```

Then:

1. Set `bundle_id = "medium_3_0"` in `terraform.tfvars` and run `tofu apply`. The static IP moves to the new instance, so DNS stays put.
2. A replacement instance gets `first-boot.sh` only when `adopt_existing = false`. Otherwise redo [step 2](#2-run-the-first-boot-steps-by-hand).
3. Redo steps 3 and 4.
4. Restore with `docker compose exec -T db pg_restore -U rexcheck -d rexcheck_production --clean < rexcheck.dump`.

## Firewall changes

`ssh_cidrs` limits who can reach port 22. Changing it, or any port rule, makes OpenTofu replace the whole firewall resource, which closes the ports for a few seconds. Lightsail's browser SSH also connects over port 22, so narrowing it to your own IP blocks the browser console.

## Backups

Nothing is backed up automatically. Either turn on Lightsail automatic snapshots for the instance (console → instance → *Snapshots*; billed per GB), or run the `pg_dump` above from cron and copy the file off the box. Redis holds only the ingestion queue and cache, which refill within minutes.

## Tearing down

`tofu destroy` deletes the instance, static IP and firewall rules, plus the key pair if OpenTofu created one. Delete the Cloudflare record by hand.
