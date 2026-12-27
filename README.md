# aio-dev (nginx + PHP-FPM + Go + Node + Claude Code)

All-in-one **local development sandbox** on Ubuntu 26.04: nginx and PHP-FPM serve your project,
Go and Node are ready for builds and tooling, and Claude Code runs as a non-root user so it can work
without permission prompts inside the container.
Docker Hub: [`huuphuc/aio-dev`](https://hub.docker.com/r/huuphuc/aio-dev) ·
Source: [`huuphuc/docker-aio-dev`](https://github.com/huuphuc/docker-aio-dev)

> **Development only.** Errors are displayed in the browser, `memory_limit` is unlimited by default
> and the `dev` user has passwordless sudo. Do not use it for staging or production.

## What's included

- Nginx and PHP-FPM 8.5, connected through `/run/php/php-fpm.sock`, both running under supervisord.
- PHP extensions: `mysql` (mysqli/PDO), `gmp`, `bcmath`, `bz2`, `curl`, `gd`, `intl`, `mbstring`,
  `readline`, `soap`, `xml`, `zip`, `redis`, `imagick`, `opcache`. Composer 2.
- Go 1.27 (latest patch release at build time).
- Node 26 LTS (latest release at build time) with npm and pnpm.
- Claude Code (native install, auto-updates itself).
- git, gh, openssh-client, zsh, ripgrep, jq, vim, curl, build-essential.

## Tags

| Tag | Meaning |
| --- | --- |
| `latest` | Newest build. Moves whenever the image is rebuilt. |
| `v<release>`, e.g. `v1.0` | A release of this repository. Never overwritten; pin this for reproducible setups. |
| `<YYYYMMDD>`, e.g. `20261117` | A rebuild made on that day to pick up PHP/Go/Node/Ubuntu updates. |

Every tag is available for `linux/amd64` and `linux/arm64`. The exact versions inside a tag are listed in
the summary of the [Publish workflow run](https://github.com/huuphuc/docker-aio-dev/actions/workflows/publish.yml) that built it.

## Quick start

Save as `compose.yaml` in your project:

```yaml
services:
  app:
    image: huuphuc/aio-dev:latest
    volumes:
      - .:/var/www/dev
      - aio-claude:/home/dev/.claude   # Claude Code login, settings, sessions
      - aio-local:/home/dev/.local     # claude binary + its auto-updates, npm/pnpm globals, shell history
      - aio-config:/home/dev/.config   # git config (and gh login, if you use gh)
      - aio-ssh:/home/dev/.ssh         # sandbox SSH key and known_hosts
    ports:
      - "127.0.0.1:8080:80"

volumes:
  aio-claude:
  aio-local:
  aio-config:
  aio-ssh:
```

```bash
docker compose up -d
docker compose exec app zsh          # shell as "dev" in /var/www/dev
```

Open http://localhost:8080. Nginx serves **`/var/www/dev/public`** and sends every request that is not a
file to `public/index.php`, so front-controller frameworks (Laravel, Symfony, …) work out of the box.

The four volumes are what makes logins survive `docker compose down`, image upgrades and rebuilds.
They are named volumes on purpose: the first time one is mounted, Docker fills it from the image (this is
how the claude binary gets into `aio-local`). An empty bind mount would hide those files.
Projects that use the same volume names share one login; use different names to keep them apart.

## Claude Code

```bash
docker compose exec app claude                                  # first run: sign in
docker compose exec app claude --dangerously-skip-permissions   # no permission prompts
```

**Sign in.** Run `claude` and follow the prompt. If the browser shows a `localhost` error, copy the login
URL into your browser and paste the code back into the terminal. The login is stored in `aio-claude`,
so you only do this once. Alternatively, run `claude setup-token` on your host and pass the token as
`CLAUDE_CODE_OAUTH_TOKEN` in `environment:`.

**Updates.** Claude Code is installed with the native installer into `~/.local`, owned by `dev`, so it
updates itself in the background. Because `~/.local` is the `aio-local` volume, updates are kept when the
container is recreated.

**Safety.** `--dangerously-skip-permissions` lets Claude run anything inside the container without asking,
including `sudo`. It can read everything in the container (the Claude token, the sandbox SSH key) and edit
every file in your mounted project, which appears directly on your host. Use it with repositories you
trust, and do not mount host secrets such as `~/.ssh` or cloud credentials.

## Git over SSH

On first start the container generates a dedicated SSH key for the sandbox in `aio-ssh` and prints the
public key to the container log:

```bash
docker compose logs app | grep 'SSH public key'
# or
docker compose exec app cat /home/dev/.ssh/id_ed25519.pub
```

Add it to GitHub. A **deploy key** with write access on each repository you work on is the safest choice:
if the key leaks, only those repositories are affected. Adding it as an account SSH key works for every
repository, but then anything running in the sandbox can push to all of them. Revoke it on GitHub at any
time; delete the `aio-ssh` volume to get a new key.

GitHub's SSH host keys are built into the image (`/etc/ssh/ssh_known_hosts`), so the first push does not
prompt. Host keys of other servers are remembered in `~/.ssh/known_hosts` in the same volume.

Set your identity once; it is stored in `aio-config`:

```bash
docker compose exec app git config --global user.name "Your Name"
docker compose exec app git config --global user.email you@example.com
```

**Use an existing key instead:** copy it into the volume once.

```bash
docker compose cp ~/.ssh/my_key app:/home/dev/.ssh/id_ed25519
docker compose exec app sh -c 'sudo chown dev:dev ~/.ssh/id_ed25519 && chmod 600 ~/.ssh/id_ed25519 && ssh-keygen -y -f ~/.ssh/id_ed25519 > ~/.ssh/id_ed25519.pub'
```

**Use your host's ssh-agent instead** (Docker Desktop and OrbStack): the container can sign with your
keys without ever seeing them, but only while the agent is running and has the keys loaded.

```yaml
    volumes:
      - /run/host-services/ssh-auth.sock:/run/host-services/ssh-auth.sock
    environment:
      SSH_AUTH_SOCK: /run/host-services/ssh-auth.sock
```

If `ssh-add -l` in the container reports a permission error, run
`sudo chmod 666 /run/host-services/ssh-auth.sock` inside it.

## Configuration

**User.** Everything runs as `dev` (uid 1000, shell zsh, passwordless sudo): your shell, Claude Code,
and the PHP-FPM workers and nginx workers. Files created by PHP, composer, npm, go or Claude therefore all
have the same owner. To match a different uid on a Linux host, build with
`--build-arg USER_UID=$(id -u) --build-arg USER_GID=$(id -g)`.

**PHP settings.** The image's overrides live in `/etc/php/8.5/{fpm,cli}/conf.d/99-custom.ini`
(see [`configs/php.ini`](configs/php.ini)): errors displayed, limits from the environment variables below,
and OPcache enabled. OPcache checks files on every request, so code changes show up without a restart.

| Variable | php.ini setting | Default |
| --- | --- | --- |
| `PHP_MEMORY_LIMIT` | `memory_limit` | `-1` (unlimited) |
| `PHP_UPLOAD_MAX_FILESIZE` | `upload_max_filesize` | `100M` |
| `PHP_POST_MAX_SIZE` | `post_max_size` | `100M` |

Nginx accepts request bodies up to 100M (`client_max_body_size`).

**Nginx.** The site config is `/etc/nginx/conf.d/default.conf` (see [`configs/default.conf`](configs/default.conf)).
Mount your own file over it to change it. Only port 80 is served; publish extra ports in `ports:` for Go or
Node dev servers (bind them to `0.0.0.0` inside the container).

**Processes.** Nginx and PHP-FPM run under supervisord and are restarted automatically if they crash.
Use `sudo supervisorctl status`. To run extra processes, add a program file to `/etc/supervisor/conf.d/`.

**Go.** `GOPATH` is `/home/dev/go`. It is not a volume, so the module cache is rebuilt after the container
is recreated; add `- aio-go:/home/dev/go` to keep it.

**Logs.** Nginx, PHP-FPM and PHP errors go to the container output (`docker compose logs app`).

## Building locally

```bash
./build.sh                    # build and test with the defaults (ARGs in the Dockerfile)
PHP_VERSION=8.4 ./build.sh    # override PHP_VERSION, GO_VERSION or NODE_MAJOR
TEST_ONLY=1 ./build.sh        # re-test the locally built "aio-dev" image without rebuilding
```

Tests are [goss](https://github.com/goss-org/goss) checks in [`goss.yaml`](goss.yaml), run with dgoss against a
fresh container. `build.sh` downloads goss into `~/.cache/goss` the first time. Local builds are tagged
`aio-dev` and are never pushed.

## Releasing (maintainers)

Images are published to Docker Hub only by GitHub Actions. Pull requests and pushes to `main` lint the
Dockerfile, then build and test on both architectures, but publish nothing.

- **Release:** push a git tag, e.g. `git tag v1.0 && git push origin v1.0`. Publishes `v1.0` and `latest`.
  A release tag that already exists on Docker Hub is never overwritten; the run fails instead.
- **Rebuild for updates:** Actions → **Publish** → **Run workflow**. Publishes `<YYYYMMDD>` and `latest`.

Nothing is tagged unless the image builds, passes `goss.yaml` and has no CRITICAL/HIGH vulnerability with an
available fix (Trivy) on both architectures. The workflow needs the `DOCKERHUB_USERNAME` and `DOCKERHUB_TOKEN`
secrets (token with Read, Write, Delete scope, for the Docker Hub description).
