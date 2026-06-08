#!/usr/bin/env bash
# recover.sh — Interactive console menu to manage server recovery operations

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# Source credentials from .env if present
if [[ -f "$script_dir/.env" ]]; then
  source "$script_dir/.env"
fi

# Ensure server context is loaded
if [[ -z "$SERVER_ALIAS" ]]; then
  echo "No server context loaded. Sourcing configuration selector..."
  # Source use-physical-server.sh directly
  if [[ -f "$script_dir/use-physical-server.sh" ]]; then
    # We must run it in our current subshell. We pass arguments if any were passed to recover.sh
    source "$script_dir/use-physical-server.sh" "$@"
  else
    echo "Error: use-physical-server.sh not found." >&2
    exit 1
  fi
fi

# Re-check after attempting to source
if [[ -z "$SERVER_ALIAS" ]]; then
  echo "Error: No server selected. Exiting." >&2
  exit 1
fi

while true; do
  echo ""
  echo "========================================================"
  echo "  RECOVERY TOOLKIT: $SERVER_ALIAS ($PUBLIC_IP)"
  echo "========================================================"
  echo "  1) Check Robot Status      8) Unseal Vault"
  echo "  2) Activate Rescue Mode    9) Take Vault Snapshot Backup"
  echo "  3) Trigger Reset Server   10) Run Proxmox Health Checks"
  echo "  4) Get VNC Console Info   11) Run Network Diagnostics"
  echo "  5) Unlock Switch Firewall 12) Check RAID array health"
  echo "  6) Poll SSH Recovery      13) Switch Server Context"
  echo "  7) WireGuard Repair (wg)  14) Exit"
  echo "========================================================"
  echo -n "Select option (1-14): "
  read -r option

  case "$option" in
    1)
      bash "$script_dir/tools/robot-status.sh"
      ;;
    2)
      bash "$script_dir/tools/rescue-activate.sh"
      ;;
    3)
      bash "$script_dir/tools/reset-server.sh"
      ;;
    4)
      bash "$script_dir/tools/vnc-console.sh"
      ;;
    5)
      bash "$script_dir/tools/firewall-unlock.sh"
      ;;
    6)
      bash "$script_dir/tools/ssh-recover.sh"
      ;;
    7)
      bash "$script_dir/tools/wg-repair.sh"
      ;;
    8)
      bash "$script_dir/tools/vault-unseal.sh"
      ;;
    9)
      bash "$script_dir/tools/snapshot-backup.sh"
      ;;
    10)
      bash "$script_dir/tools/proxmox-check.sh"
      ;;
    11)
      bash "$script_dir/tools/network-diag.sh"
      ;;
    12)
      bash "$script_dir/tools/raid-check.sh"
      ;;
    13)
      # Unload variables and source loader again
      source "$script_dir/use-physical-server.sh"
      ;;
    14|exit|q)
      echo "Goodbye."
      break
      ;;
    *)
      echo "Invalid option. Please choose 1 to 14."
      ;;
  esac
  
  if [[ "$option" != "13" ]]; then
    echo ""
    echo -n "Press Enter to return to menu... "
    read -r
  fi
done
