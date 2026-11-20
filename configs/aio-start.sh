#!/bin/bash
# Container start (runs as dev): prepare dev's persisted directories, then start nginx and
# php-fpm under supervisord as root. sudo -E keeps PHP_* variables for configs/php.ini.
set -euo pipefail

# Volumes created empty or by an older image, and bind mounts, may be owned by root.
for dir in "${HOME}/.claude" "${HOME}/.local" "${HOME}/.config" "${HOME}/.ssh"; do
  if [[ -d "${dir}" && ! -O "${dir}" ]]; then
    sudo chown -R dev:dev "${dir}"
  fi
done
mkdir -p "${HOME}/.local/bin" "${HOME}/.local/state/zsh" "$(dirname "${GIT_CONFIG_GLOBAL}")"
chmod 700 "${HOME}/.ssh"

if [[ ! -x "${HOME}/.local/bin/claude" ]]; then
  echo "aio-dev: claude is not in ~/.local/bin (empty ~/.local mount?). Install it with: curl -fsSL https://claude.ai/install.sh | bash" >&2
fi

# Sandbox SSH key, kept in the ~/.ssh volume. Add the public key to GitHub (deploy key recommended).
key="${HOME}/.ssh/id_ed25519"
if [[ ! -f "${key}" ]]; then
  ssh-keygen -q -t ed25519 -N "" -C "aio-dev" -f "${key}"
  echo "aio-dev: generated a new SSH key at ~/.ssh/id_ed25519"
fi
if [[ -f "${key}.pub" ]]; then
  echo "aio-dev: SSH public key: $(cat "${key}.pub")"
fi

exec sudo -E /usr/bin/supervisord -c /etc/supervisor/supervisord.conf
