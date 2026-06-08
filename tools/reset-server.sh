#!/usr/bin/env bash
# tools/reset-server.sh — Triggers a hardware reset or reboot for a Hetzner server

_run_reset_server() {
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
  local force=false
  local dry_run=false

  # Parse arguments
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --type)
        reset_type="$2"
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

  if [[ "$reset_type" != "hw" && "$reset_type" != "sw" && "$reset_type" != "man" ]]; then
    echo "Error: Invalid reset type '$reset_type'. Must be hw, sw, or man." >&2
    return 1
  fi

  # Safety confirmation
  if [[ "$force" == "false" && "$dry_run" == "false" ]]; then
    echo "  ⚠  About to trigger $reset_type reset for: $SERVER_ALIAS"
    echo "     IP:    $PUBLIC_IP"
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

  echo "Triggering $reset_type reset for server ${SERVER_NUMBER:-$PUBLIC_IP}..."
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
}

# Run
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  if [[ $# -eq 0 ]]; then
    _run_reset_server
  else
    _run_reset_server "$@"
  fi
else
  _run_reset_server "$@"
  exit $?
fi
unset -f _run_reset_server
