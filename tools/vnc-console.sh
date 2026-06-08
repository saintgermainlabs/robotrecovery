#!/usr/bin/env bash
# tools/vnc-console.sh — Activates or queries the VNC installation console

_run_vnc_console() {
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

  local activate=false
  local dry_run=false
  local vnc_dist="debian"
  local vnc_lang="en_US"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --activate)
        activate=true
        shift
        ;;
      --dist)
        vnc_dist="$2"
        shift 2
        ;;
      --lang)
        vnc_lang="$2"
        shift 2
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

  # Step 1: Query VNC status
  echo "Querying VNC status for server ${SERVER_NUMBER:-$PUBLIC_IP}..."

  if [[ "$dry_run" == "true" ]]; then
    echo "[DRY RUN] Would call API: GET /boot/${SERVER_NUMBER:-$PUBLIC_IP}/vnc"
    if [[ "$activate" == "true" ]]; then
      echo "[DRY RUN] Would call API: POST /boot/${SERVER_NUMBER:-$PUBLIC_IP}/vnc with data: dist=$vnc_dist&lang=$vnc_lang"
    fi
    return 0
  fi

  local status_resp
  status_resp=$(robot_api GET "/boot/${SERVER_NUMBER:-$PUBLIC_IP}/vnc")
  if [[ $? -ne 0 ]]; then
    echo "Failed to query VNC status." >&2
    return 1
  fi

  local is_active
  is_active=$(echo "$status_resp" | jq -r '.vnc.active // "false"')

  if [[ "$is_active" == "false" || "$activate" == "true" ]]; then
    if [[ "$activate" == "true" ]]; then
      echo "Activating VNC with dist=$vnc_dist and lang=$vnc_lang..."
      local post_data="dist=${vnc_dist}&lang=${vnc_lang}"
      local act_resp
      act_resp=$(robot_api POST "/boot/${SERVER_NUMBER:-$PUBLIC_IP}/vnc" "$post_data")
      if [[ $? -ne 0 ]]; then
        echo "Failed to activate VNC." >&2
        return 1
      fi
      status_resp="$act_resp"
      is_active="true"
    else
      echo "VNC is currently inactive. Run with --activate to enable it."
      local dists
      dists=$(echo "$status_resp" | jq -r '.vnc.dist[]? // empty')
      if [[ -n "$dists" ]]; then
        echo "Available distributions:"
        echo "$dists" | sed 's/^/  - /'
      fi
      return 0
    fi
  fi

  # Extract active VNC info
  local vnc_ip
  vnc_ip=$(echo "$status_resp" | jq -r '.vnc.server_ip // PUBLIC_IP')
  local vnc_password
  vnc_password=$(echo "$status_resp" | jq -r '.vnc.password // empty')

  echo "--------------------------------------------------------"
  echo "  VNC Console Connection Details"
  echo "--------------------------------------------------------"
  echo "  Host:         $vnc_ip"
  echo "  Port:         5901 (display :1)"
  echo "  Password:     $vnc_password"
  echo "--------------------------------------------------------"
  echo "  Run to view:"
  echo "  vncviewer ${vnc_ip}::5901"
  echo "--------------------------------------------------------"

  if command -v vncviewer &>/dev/null; then
    echo -n "VNC Viewer is installed. Do you want to open it now? (y/N): "
    local confirm
    read -r confirm
    if [[ "$confirm" =~ ^[yY](es)?$ ]]; then
      echo "Starting vncviewer..."
      vncviewer "${vnc_ip}::5901" &
    fi
  fi
}

# Run
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  if [[ $# -eq 0 ]]; then
    _run_vnc_console
  else
    _run_vnc_console "$@"
  fi
else
  _run_vnc_console "$@"
  exit $?
fi
unset -f _run_vnc_console
