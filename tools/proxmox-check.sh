#!/usr/bin/env bash
# tools/proxmox-check.sh — Connects to Proxmox node over SSH and dumps status

_run_proxmox_check() {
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

  # Setup SSH options
  local ssh_opts=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null)
  if [[ -n "$SERVER_SSH_KEY" ]]; then
    local expanded_key="${SERVER_SSH_KEY/#\~/$HOME}"
    ssh_opts+=(-i "$expanded_key")
  fi

  local target_host="$PUBLIC_IP"
  if [[ -n "$WG_IP" ]]; then
    if ping -c 1 -W 2 "$WG_IP" &>/dev/null; then
      target_host="$WG_IP"
    fi
  fi

  echo "Running Proxmox health checks on root@$target_host..."
  if [[ "$dry_run" == "true" ]]; then
    echo "[DRY RUN] Would run: ssh root@$target_host 'pveversion; qm list; pct list; pvesm status; systemctl status pve-cluster ...'"
    return 0
  fi

  # Run diagnostic script on remote host
  ssh "${ssh_opts[@]}" root@"$target_host" bash -s << 'EOF' 2>/dev/null
    echo "--------------------------------------------------------"
    echo "  Proxmox VE Node Health Check"
    echo "--------------------------------------------------------"
    echo "Node Version:"
    pveversion 2>/dev/null || echo "pveversion command not found. Is this a Proxmox node?"
    
    echo ""
    echo "--------------------------------------------------------"
    echo "Virtual Machines (KVM):"
    if command -v qm &>/dev/null; then
      qm list
    else
      echo "qm command not found."
    fi
    
    echo ""
    echo "--------------------------------------------------------"
    echo "Containers (LXC):"
    if command -v pct &>/dev/null; then
      pct list
    else
      echo "pct command not found."
    fi

    echo ""
    echo "--------------------------------------------------------"
    echo "Storage Status:"
    if command -v pvesm &>/dev/null; then
      pvesm status
    else
      echo "pvesm command not found."
    fi

    echo ""
    echo "--------------------------------------------------------"
    echo "Key Systemd Services Status:"
    for service in pve-cluster pvedaemon pveproxy pvestatd pve-ha-lrm pve-ha-crm; do
      if systemctl is-active --quiet "$service" 2>/dev/null; then
        printf "  %-20s \e[32mACTIVE\e[0m\n" "$service"
      else
        printf "  %-20s \e[31mINACTIVE/FAILED\e[0m\n" "$service"
      fi
    done
    echo "--------------------------------------------------------"
EOF
}

# Run
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  if [[ $# -eq 0 ]]; then
    _run_proxmox_check
  else
    _run_proxmox_check "$@"
  fi
else
  _run_proxmox_check "$@"
  exit $?
fi
unset -f _run_proxmox_check
