#!/usr/bin/env bash
# tools/rescue-activate.sh — Activates Hetzner rescue mode, reboots, and connects via SSH

_run_rescue_activate() {
  local script_dir
  script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

  if [[ -f "$script_dir/../lib/robot-auth.sh" ]]; then
    # shellcheck source=lib/robot-auth.sh
    source "$script_dir/../lib/robot-auth.sh"
  else
    echo "Error: robot-auth.sh dependency not found." >&2
    return 1
  fi

  if [[ -z "$SERVER_ALIAS" ]]; then
    echo "Run: source use-physical-server.sh first" >&2
    return 1
  fi
  if [[ -z "$PUBLIC_IP" ]]; then
    echo "No PUBLIC_IP set — check your config" >&2
    return 1
  fi

  local reset_type="hw"
  local rescue_os="linux"
  local trigger_reset=true
  local open_ssh=true
  local timeout=600
  local force=false
  local dry_run=false
  local password_only=false

  # Parse arguments
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --type)
        reset_type="$2"
        shift 2
        ;;
      --os)
        rescue_os="$2"
        shift 2
        ;;
      --no-reset)
        trigger_reset=false
        shift
        ;;
      --no-connect)
        open_ssh=false
        shift
        ;;
      --password-only|--no-key)
        password_only=true
        shift
        ;;
      --timeout)
        timeout="$2"
        shift 2
        ;;
      --force)
        force=true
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

  # Validate arguments
  if [[ "$reset_type" != "hw" && "$reset_type" != "sw" && "$reset_type" != "man" ]]; then
    echo "Error: Invalid reset type '$reset_type'. Must be hw, sw, or man." >&2
    return 1
  fi
  if [[ "$rescue_os" != "linux" && "$rescue_os" != "freebsd" ]]; then
    echo "Error: Invalid rescue OS '$rescue_os'. Must be linux or freebsd." >&2
    return 1
  fi

  # Safety confirmation
  if [[ "$trigger_reset" == "true" && "$force" == "false" && "$dry_run" == "false" ]]; then
    echo "  ⚠  About to hardware reset: $SERVER_ALIAS"
    echo "     IP:       $PUBLIC_IP"
    echo "     Reset:    $reset_type"
    if [[ "$password_only" == "true" ]]; then
      echo "     Rescue:   $rescue_os (Password-only)"
    else
      echo "     Rescue:   $rescue_os"
    fi
    echo ""
    echo "  This will immediately cut power/reset the server."
    echo -n "  Type the server alias to confirm: "
    local confirmation
    read -r confirmation
    if [[ "$confirmation" != "$SERVER_ALIAS" ]]; then
      echo "Confirmation failed. Aborting."
      return 1
    fi
  fi

  # Step 1: Enable rescue mode
  echo "[1/2] Activating rescue mode for server ${SERVER_NUMBER:-$PUBLIC_IP}..."
  local data="os=${rescue_os}&arch=64"
  if [[ "$password_only" == "false" && -n "$RESCUE_SSH_KEY_FP" ]]; then
    data+="&authorized_key=${RESCUE_SSH_KEY_FP}"
  fi

  if [[ "$dry_run" == "true" ]]; then
    if [[ "$password_only" == "true" ]]; then
      echo "[DRY RUN] Would call API: POST /boot/${SERVER_NUMBER:-$PUBLIC_IP}/rescue with data: $data (no key)"
    else
      echo "[DRY RUN] Would call API: POST /boot/${SERVER_NUMBER:-$PUBLIC_IP}/rescue with data: $data"
    fi
  else
    local rescue_resp
    rescue_resp=$(robot_api POST "/boot/${SERVER_NUMBER:-$PUBLIC_IP}/rescue" "$data")
    if [[ $? -ne 0 ]]; then
      echo "Failed to activate rescue mode." >&2
      return 1
    fi
    echo "Rescue activated successfully."
    # If no key fingerprint is configured, Hetzner generates a password
    local generated_pass
    generated_pass=$(echo "$rescue_resp" | jq -r '.rescue.password // empty')
    if [[ -n "$generated_pass" ]]; then
      echo "      Temporary root password: $generated_pass  ← SAVE THIS!"
      export RESCUE_PASSWORD="$generated_pass"
    fi
  fi

  # Step 2: Trigger reset
  if [[ "$trigger_reset" == "true" ]]; then
    echo "[2/2] Triggering $reset_type reset..."
    if [[ "$dry_run" == "true" ]]; then
      echo "[DRY RUN] Would call API: POST /reset/${SERVER_NUMBER:-$PUBLIC_IP} with data: type=$reset_type"
    else
      local reset_resp
      reset_resp=$(robot_api POST "/reset/${SERVER_NUMBER:-$PUBLIC_IP}" "type=$reset_type")
      if [[ $? -ne 0 ]]; then
        echo "Failed to trigger reset." >&2
        return 1
      fi
      local actual_type
      actual_type=$(echo "$reset_resp" | jq -r '.reset.type // empty')
      echo "Reset type sent: ${actual_type:-$reset_type}"
    fi
  fi

  # Step 3: Polling and connection
  if [[ "$open_ssh" == "true" ]]; then
    if [[ "$dry_run" == "true" ]]; then
      echo "[DRY RUN] Would poll SSH on $PUBLIC_IP:22 and connect."
    else
      echo "Waiting for SSH on ${PUBLIC_IP} (timeout ${timeout}s)..."
      local start_time
      start_time=$(date +%s)
      local deadline=$((start_time + timeout))
      local connected=false

      while [[ $(date +%s) -lt $deadline ]]; do
        if [[ "$password_only" == "true" ]]; then
          timeout 2 bash -c "cat < /dev/null > /dev/tcp/$PUBLIC_IP/22" 2>/dev/null
          if [[ $? -eq 0 ]]; then
            connected=true
            break
          fi
        else
          local ssh_opts=(-o ConnectTimeout=5 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes)
          if [[ -n "$SERVER_SSH_KEY" ]]; then
            local expanded_key="${SERVER_SSH_KEY/#\~/$HOME}"
            ssh_opts+=(-i "$expanded_key")
          fi

          ssh "${ssh_opts[@]}" root@"$PUBLIC_IP" true 2>/dev/null
          if [[ $? -eq 0 ]]; then
            connected=true
            break
          fi
        fi
        printf "."
        sleep 10
      done
      echo ""

      if [[ "$connected" == "true" ]]; then
        echo "SSH is up! Connecting..."
        local interactive_ssh_opts=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null)
        if [[ "$password_only" == "false" && -n "$SERVER_SSH_KEY" ]]; then
          local expanded_key="${SERVER_SSH_KEY/#\~/$HOME}"
          interactive_ssh_opts+=(-i "$expanded_key")
        fi
        if [[ "$password_only" == "true" && -n "$RESCUE_PASSWORD" ]] && command -v sshpass &>/dev/null; then
          SSHPASS="$RESCUE_PASSWORD" sshpass -e ssh "${interactive_ssh_opts[@]}" root@"$PUBLIC_IP"
        else
          ssh "${interactive_ssh_opts[@]}" root@"$PUBLIC_IP"
        fi
      else
        echo "SSH did not come up within the timeout. Please check the server status manually."
        return 1
      fi
    fi
  fi
}

# Run with script arguments
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  if [[ $# -eq 0 ]]; then
    _run_rescue_activate
  else
    _run_rescue_activate "$@"
  fi
else
  _run_rescue_activate "$@"
  exit $?
fi
unset -f _run_rescue_activate
