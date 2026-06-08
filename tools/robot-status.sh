#!/usr/bin/env bash
# tools/robot-status.sh — Queries Hetzner Robot API for status dashboard

_run_robot_status() {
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

  local dry_run=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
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

  echo "Fetching Robot API status for $SERVER_ALIAS (Server #${SERVER_NUMBER:-$PUBLIC_IP})..."
  if [[ "$dry_run" == "true" ]]; then
    echo "[DRY RUN] Would query endpoints:"
    echo "  - GET /server/${SERVER_NUMBER:-$PUBLIC_IP}"
    echo "  - GET /boot/${SERVER_NUMBER:-$PUBLIC_IP}/rescue"
    echo "  - GET /firewall/${PUBLIC_IP}"
    echo "  - GET /reset/${SERVER_NUMBER:-$PUBLIC_IP}"
    return 0
  fi

  # Query Server Info
  local srv_json
  srv_json=$(robot_api GET "/server/${SERVER_NUMBER:-$PUBLIC_IP}")
  if [[ $? -ne 0 ]]; then
    echo "Error: Failed to query server info." >&2
    return 1
  fi

  # Query Rescue Info
  local rescue_json
  rescue_json=$(robot_api GET "/boot/${SERVER_NUMBER:-$PUBLIC_IP}/rescue")
  local rescue_active="false"
  if [[ $? -eq 0 ]]; then
    rescue_active=$(echo "$rescue_json" | jq -r '.rescue.active // "false"')
  fi

  # Query Firewall Info
  local firewall_json
  firewall_json=$(robot_api GET "/firewall/${PUBLIC_IP}")
  local fw_status="unknown"
  if [[ $? -eq 0 ]]; then
    fw_status=$(echo "$firewall_json" | jq -r '.firewall.status // "disabled"')
  fi

  # Query Reset Info (to see supported types)
  local reset_json
  reset_json=$(robot_api GET "/reset/${SERVER_NUMBER:-$PUBLIC_IP}")
  local reset_types=""
  if [[ $? -eq 0 ]]; then
    reset_types=$(echo "$reset_json" | jq -r '.reset.type[]? // empty' | tr '\n' ' ' | sed 's/ $//')
  fi

  # Parse server JSON details
  local name
  name=$(echo "$srv_json" | jq -r '.server.server_name // "N/A"')
  local ip
  ip=$(echo "$srv_json" | jq -r '.server.server_ip // "N/A"')
  local dc
  dc=$(echo "$srv_json" | jq -r '.server.dc // "N/A"')
  local status
  status=$(echo "$srv_json" | jq -r '.server.status // "N/A"')
  local product
  product=$(echo "$srv_json" | jq -r '.server.product // "N/A"')
  local cancelled
  cancelled=$(echo "$srv_json" | jq -r '.server.cancelled // "false"')

  # Print Status Dashboard
  echo "========================================================"
  echo "  Hetzner Robot Status: $SERVER_ALIAS"
  echo "========================================================"
  printf "  %-20s %s\n" "Robot Name:" "$name"
  printf "  %-20s %s\n" "Product / Model:" "$product"
  printf "  %-20s %s\n" "Datacenter:" "$dc"
  printf "  %-20s %s\n" "Server Status:" "$status"
  if [[ "$cancelled" == "true" ]]; then
    printf "  %-20s \e[31mYES\e[0m\n" "Cancelled:"
  else
    printf "  %-20s %s\n" "Cancelled:" "No"
  fi
  echo "--------------------------------------------------------"
  
  if [[ "$rescue_active" == "true" ]]; then
    printf "  %-20s \e[33mACTIVE (Boot on next reboot)\e[0m\n" "Rescue Mode:"
  else
    printf "  %-20s %s\n" "Rescue Mode:" "Inactive"
  fi

  if [[ "$fw_status" == "active" ]]; then
    printf "  %-20s \e[32mACTIVE\e[0m\n" "Switch Firewall:"
  else
    printf "  %-20s %s\n" "Switch Firewall:" "Disabled"
  fi

  printf "  %-20s %s\n" "Supported Resets:" "${reset_types:-hw}"
  echo "========================================================"
}

# Run
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  if [[ $# -eq 0 ]]; then
    _run_robot_status
  else
    _run_robot_status "$@"
  fi
else
  _run_robot_status "$@"
  exit $?
fi
unset -f _run_robot_status
