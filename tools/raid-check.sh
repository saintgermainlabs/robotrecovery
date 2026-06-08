#!/usr/bin/env bash
# tools/raid-check.sh — Remote script to check RAID array health status

_run_raid_check() {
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

  echo "Checking RAID status on root@$target_host..."
  if [[ "$dry_run" == "true" ]]; then
    echo "[DRY RUN] Would run SSH command: cat /proc/mdstat and check mdadm arrays"
    return 0
  fi

  # Run check remotely
  ssh "${ssh_opts[@]}" root@"$target_host" bash -s << 'EOF' 2>/dev/null
    echo "========================================================"
    echo "  RAID array details (/proc/mdstat):"
    echo "========================================================"
    if [ -f /proc/mdstat ]; then
      cat /proc/mdstat
      
      # Extract md devices
      md_devs=$(grep -o "^md[0-9]\+" /proc/mdstat)
      if [ -n "$md_devs" ]; then
        echo ""
        echo "Detailed mdadm status:"
        echo "--------------------------------------------------------"
        for dev in $md_devs; do
          echo "Array: /dev/$dev"
          if command -v mdadm &>/dev/null; then
            mdadm --detail "/dev/$dev" | grep -E "(State :|Active Devices|Failed Devices|Spare Devices)"
            # Check for degraded array
            if mdadm --detail "/dev/$dev" | grep -q "degraded"; then
              echo -e "  \e[31m[ALERT] Array /dev/$dev is DEGRADED!\e[0m"
            else
              echo -e "  \e[32m[OK] Array /dev/$dev is healthy.\e[0m"
            fi
          else
            echo "  mdadm command not found."
          fi
          echo "--------------------------------------------------------"
        done
      else
        echo "No software RAID arrays active in /proc/mdstat."
      fi
    else
      echo "/proc/mdstat not found. Not a software RAID host."
    fi
    echo "========================================================"
EOF
}

# Run
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  if [[ $# -eq 0 ]]; then
    _run_raid_check
  else
    _run_raid_check "$@"
  fi
else
  _run_raid_check "$@"
  exit $?
fi
unset -f _run_raid_check
