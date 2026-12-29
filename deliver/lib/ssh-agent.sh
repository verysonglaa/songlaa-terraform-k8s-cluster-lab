# shellcheck shell=bash
# Sourced by the laptop scripts that SSH to the runner. They open many SSH connections, so a key
# with a passphrase is loaded into an ssh-agent once instead of asking for the passphrase every time.
#
# Usage: ensure_ssh_agent "<key>" "$@"   (before the first SSH connection and other side effects)
# Key: <key>, else RUNNER_KEY, else ~/.ssh/id_ed25519. Nothing happens if the key has no passphrase
# or is already in the agent. Without an agent the script restarts itself under ssh-agent, which
# ends together with the script; called scripts reuse it (SSH_AUTH_SOCK).

ensure_ssh_agent() {
  local key=${1:-${RUNNER_KEY:-$HOME/.ssh/id_ed25519}}
  shift

  [[ -f $key ]] || return 0
  ssh-keygen -y -P '' -f "$key" >/dev/null 2>&1 && return 0 # no passphrase

  local rc=0
  ssh-add -l >/dev/null 2>&1 || rc=$?
  if ((rc == 2)); then # no agent reachable
    [[ -z ${_SONGLAA_SSH_AGENT:-} ]] || return 0
    export _SONGLAA_SSH_AGENT=1
    exec ssh-agent "$BASH" "$0" "$@"
  fi

  local pub=$key.pub fp
  [[ -f $pub ]] || pub=$key
  fp=$(ssh-keygen -lf "$pub" 2>/dev/null | awk '{print $2}')
  [[ -n $fp ]] && ssh-add -l 2>/dev/null | grep -qF "$fp" && return 0

  echo "Loading $key into the ssh-agent (for 2 hours), so the passphrase is asked only once."
  ssh-add -t 2h "$key" || echo "WARNING: ssh-add failed, SSH will ask for the passphrase on every connection." >&2
}
