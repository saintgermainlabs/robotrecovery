#!/usr/bin/env bash
# tools/ssh-recover.sh — Polls SSH on public/WireGuard IPs and auto-connects when ready

_run_ssh_recover() {
  local script_dir
  script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

  if [[ -z "$SERVER_ALIAS" ]]; then
    echo "Run: source use-physical-server.sh first" >&2
    return 1
  fi
  if [[ -z "$PUBLIC_IP" ]]; then
    echo "No PUBLIC_IP set — check your config" >&2
    return 1
  fi

  local timeout=300
  local port=22
  local try_wg=false
  local dry_run=false
  local password_only=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --wg|--wireguard)
        try_wg=true
        shift
        ;;
      --timeout)
        timeout="$2"
        shift 2
        ;;
      --port)
        port="$2"
        shift 2
        ;;
      --password-only|--no-key)
        password_only=true
        shift
        ;;
      --dry-run)
        dry_run=true
        shift
        ;;
      *)
        echo "Unknown argument: $1" >&2
        return 1
        ;;
    esac
  done

  # Determine target IPs
  local target_ips=()
  if [[ "$try_wg" == "true" ]]; then
    if [[ -n "$WG_IP" ]]; then
      target_ips+=("$WG_IP")
    else
      echo "Warning: WireGuard requested but WG_IP is not set in config. Falling back to public IP."
    fi
  fi
  target_ips+=("$PUBLIC_IP")

  if [[ "$dry_run" == "true" ]]; then
    echo "[DRY RUN] Would poll SSH on target(s): ${target_ips[*]} on port $port (timeout $timeout s)"
    return 0
  fi

  local start_time
  start_time=$(date +%s)
  local deadline=$((start_time + timeout))
  local success_ip=""

  echo "Waiting for SSH to become available (timeout: ${timeout}s, port: ${port})..."
  echo "Target(s): ${target_ips[*]}"

  while [[ $(date +%s) -lt $deadline ]]; do
    for ip in "${target_ips[@]}"; do
      if [[ "$password_only" == "true" ]]; then
        timeout 2 bash -c "cat < /dev/null > /dev/tcp/$ip/$port" 2>/dev/null
        if [[ $? -eq 0 ]]; then
          success_ip="$ip"
          break 2
        fi
      else
        local ssh_opts=(-o ConnectTimeout=3 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes -p "$port")
        if [[ -n "$SERVER_SSH_KEY" ]]; then
          local expanded_key="${SERVER_SSH_KEY/#\~/$HOME}"
          ssh_opts+=(-i "$expanded_key")
        fi

        ssh "${ssh_opts[@]}" root@"$ip" true 2>/dev/null
        if [[ $? -eq 0 ]]; then
          success_ip="$ip"
          break 2
        fi
      fi
    done
    printf "."
    sleep 5
  done
  echo ""

  if [[ -n "$success_ip" ]]; then
    echo "SSH is up on $success_ip! Connecting..."
    local interactive_ssh_opts=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -p "$port")
    if [[ "$password_only" == "false" && -n "$SERVER_SSH_KEY" ]]; then
      local expanded_key="${SERVER_SSH_KEY/#\~/$HOME}"
      interactive_ssh_opts+=(-i "$expanded_key")
    fi
    if [[ "$password_only" == "true" && -n "$RESCUE_PASSWORD" ]] && command -v sshpass &>/dev/null; then
      SSHPASS="$RESCUE_PASSWORD" sshpass -e ssh "${interactive_ssh_opts[@]}" root@"$success_ip"
    else
      ssh "${interactive_ssh_opts[@]}" root@"$success_ip"
    fi
  else
    echo "SSH did not become available on any IP within the timeout." >&2
    return 1
  fi
}

# Run
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  if [[ $# -eq 0 ]]; then
    _run_ssh_recover
  else
    _run_ssh_recover "$@"
  fi
else
  _run_ssh_recover "$@"
  exit $?
fi
unset -f _run_ssh_recover
