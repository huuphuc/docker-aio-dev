FROM ubuntu:26.04

LABEL org.opencontainers.image.authors="huuphuc <phucbkit@gmail.com>" \
      org.opencontainers.image.description="Nginx + PHP-FPM + Go + Node + Claude Code sandbox for local development" \
      org.opencontainers.image.source="https://github.com/huuphuc/docker-aio-dev"

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ENV DEBIAN_FRONTEND=noninteractive \
    WORKDIR=/var/www/dev \
    DOCROOT=/var/www/dev/public

# Base tools, nginx, gh and the Sury PHP repository. Changes rarely, so it comes first.
# The ondrej/php PPA publishes no PHP packages for Ubuntu 26.04. The base image's pebble
# service manager is unused here (supervisord runs the services) and has known CVEs.
RUN apt-get update -y && apt-get -y upgrade \
    && apt-get install -y --no-install-recommends \
       ca-certificates vim curl unzip git supervisor nginx sudo zsh less jq ripgrep procps \
       openssh-client xz-utils build-essential \
    && curl -fsSL -o /tmp/debsuryorg-archive-keyring.deb https://packages.sury.org/debsuryorg-archive-keyring.deb \
    && dpkg -i /tmp/debsuryorg-archive-keyring.deb \
    && rm -f /tmp/debsuryorg-archive-keyring.deb \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/debsuryorg-archive-keyring.gpg] https://packages.sury.org/php/ $(. /etc/os-release; echo "${VERSION_CODENAME}") main" \
       > /etc/apt/sources.list.d/php.list \
    && install -d -m 0755 /etc/apt/keyrings \
    && curl -fsSL -o /etc/apt/keyrings/githubcli-archive-keyring.gpg https://cli.github.com/packages/githubcli-archive-keyring.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
       > /etc/apt/sources.list.d/github-cli.list \
    && apt-get update -y \
    && apt-get install -y --no-install-recommends gh \
    && rm -rf /etc/nginx/sites-enabled/default /var/www/html /usr/bin/pebble \
    && ln -sf /dev/stdout /var/log/nginx/access.log \
    && ln -sf /dev/stderr /var/log/nginx/error.log \
    && rm -rf /var/lib/apt/lists/*

# GitHub's published SSH host keys, so the first git push over SSH does not prompt.
# Repositories may be bind-mounted with another owner, so git trusts every directory.
RUN curl -fsSL https://api.github.com/meta \
       | jq -r '.ssh_keys[] | "github.com " + .' > /etc/ssh/ssh_known_hosts \
    && grep -q '^github.com ssh-ed25519 ' /etc/ssh/ssh_known_hosts \
    && git config --system safe.directory '*'

# Non-root user for the sandbox: claude refuses --dangerously-skip-permissions as root.
# Reuses Ubuntu's "ubuntu" user (uid 1000); pass USER_UID/USER_GID to match a Linux host.
ARG USER_UID=1000
ARG USER_GID=1000
RUN groupmod -n dev -g "${USER_GID}" ubuntu \
    && usermod -l dev -d /home/dev -m -u "${USER_UID}" -g "${USER_GID}" -s /usr/bin/zsh ubuntu \
    && echo 'dev ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/dev \
    && chmod 0440 /etc/sudoers.d/dev

# Go: latest patch release of GO_VERSION (e.g. 1.27 -> 1.27.4), checksum from go.dev.
ARG GO_VERSION=1.27
RUN arch=$(dpkg --print-architecture) \
    && release=$(curl -fsSL 'https://go.dev/dl/?mode=json&include=all' | jq -r --arg v "go${GO_VERSION}" --arg a "${arch}" \
       '[.[] | select(.stable and (.version == $v or (.version | startswith($v + ".")))) | .files[] | select(.os == "linux" and .arch == $a and .kind == "archive")][0] | "\(.filename) \(.sha256)"') \
    && file=${release% *} && sha=${release#* } \
    && curl -fsSL -o "/tmp/${file}" "https://go.dev/dl/${file}" \
    && echo "${sha}  /tmp/${file}" | sha256sum -c - \
    && tar -C /usr/local -xzf "/tmp/${file}" \
    && rm -f "/tmp/${file}"

# Node: latest release of NODE_MAJOR, checked against nodejs.org's SHASUMS256.txt.
ARG NODE_MAJOR=26
RUN arch=$(dpkg --print-architecture) \
    && case "${arch}" in amd64) arch=x64 ;; esac \
    && base="https://nodejs.org/dist/latest-v${NODE_MAJOR}.x" \
    && curl -fsSL -o /tmp/SHASUMS256.txt "${base}/SHASUMS256.txt" \
    && file=$(grep -o "node-v[0-9.]*-linux-${arch}\.tar\.xz" /tmp/SHASUMS256.txt) \
    && curl -fsSL -o "/tmp/${file}" "${base}/${file}" \
    && echo "$(grep " ${file}\$" /tmp/SHASUMS256.txt | cut -d' ' -f1)  /tmp/${file}" | sha256sum -c - \
    && tar -C /usr/local --strip-components=1 --exclude=CHANGELOG.md --exclude=LICENSE --exclude=README.md -xJf "/tmp/${file}" \
    && rm -f "/tmp/${file}" /tmp/SHASUMS256.txt \
    && npm install -g pnpm \
    && npm cache clean --force

ARG PHP_VERSION=8.5

# Package mirrors return 503 now and then; downloads are retried instead of failing the build.
RUN echo 'Acquire::Retries "10";' > /etc/apt/apt.conf.d/80-retries \
    && apt-get update -y \
    && apt-get install -y --no-install-recommends \
    php${PHP_VERSION}-fpm \
    php${PHP_VERSION}-cli \
    php${PHP_VERSION}-common \
    php${PHP_VERSION}-mysql \
    php${PHP_VERSION}-gmp \
    php${PHP_VERSION}-bcmath \
    php${PHP_VERSION}-bz2 \
    php${PHP_VERSION}-curl \
    php${PHP_VERSION}-gd \
    php${PHP_VERSION}-intl \
    php${PHP_VERSION}-mbstring \
    php${PHP_VERSION}-readline \
    php${PHP_VERSION}-soap \
    php${PHP_VERSION}-xml \
    php${PHP_VERSION}-zip \
    php${PHP_VERSION}-redis \
    php${PHP_VERSION}-imagick \
    && ln -sf /usr/sbin/php-fpm${PHP_VERSION} /usr/sbin/php-fpm \
    && ln -sf /dev/stderr /var/log/php${PHP_VERSION}-fpm.log \
    && mkdir -p /run/php ${DOCROOT} \
    && chown -R dev:dev ${WORKDIR} \
    && apt-get -y clean \
    && rm -rf /var/lib/apt/lists/*

# Defaults for configs/php.ini; override with docker run -e / compose environment.
ENV PHP_MEMORY_LIMIT=-1 \
    PHP_POST_MAX_SIZE=100M \
    PHP_UPLOAD_MAX_FILESIZE=100M

COPY --from=composer:2 /usr/bin/composer /usr/local/bin/composer
COPY ./configs/nginx.conf /etc/nginx/nginx.conf
COPY ./configs/default.conf /etc/nginx/conf.d/default.conf
COPY ./configs/www.conf /etc/php/${PHP_VERSION}/fpm/pool.d/www.conf
COPY ./configs/php.ini /etc/php/${PHP_VERSION}/fpm/conf.d/99-custom.ini
COPY ./configs/php.ini /etc/php/${PHP_VERSION}/cli/conf.d/99-custom.ini
COPY ./configs/supervisor.conf /etc/supervisor/conf.d/dev.conf
COPY ./configs/aio-start.sh /usr/local/bin/aio-start
COPY --chown=dev:dev ./configs/zshrc /home/dev/.zshrc
COPY --chown=dev:dev ./public/ ${DOCROOT}/

# Everything below lives in dev's home. ~/.claude, ~/.local, ~/.config and ~/.ssh are meant
# to be named volumes, which Docker seeds from the image the first time they are mounted.
# ~/.local holds the claude binary (auto-updated in place), npm/pnpm globals and shell history.
ENV HOME=/home/dev \
    CLAUDE_CONFIG_DIR=/home/dev/.claude \
    GIT_CONFIG_GLOBAL=/home/dev/.config/git/config \
    NPM_CONFIG_PREFIX=/home/dev/.local \
    PNPM_HOME=/home/dev/.local/share/pnpm \
    GOPATH=/home/dev/go \
    PATH=/home/dev/.local/bin:/home/dev/.local/share/pnpm:/home/dev/go/bin:/usr/local/go/bin:$PATH

USER dev

RUN mkdir -p ~/.cache ~/.claude ~/.config/git ~/.local/bin ~/.local/state/zsh ~/go/bin \
    && install -d -m 0700 ~/.ssh \
    && touch "${GIT_CONFIG_GLOBAL}" \
    && curl -fsSL https://claude.ai/install.sh | bash \
    && claude --version

WORKDIR ${WORKDIR}

EXPOSE 80/tcp

CMD ["/usr/local/bin/aio-start"]
