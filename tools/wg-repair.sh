#!/usr/bin/env bash
# tools/wg-repair.sh — Fixes WireGuard config in rescue mode and reboots the server

_run_wg_repair() {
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

  local force=false
  local dry_run=false
  local custom_config=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --force)
        force=true
        shift
        ;;
      --dry-run)
        dry_run=true
        shift
        ;;
      --config)
        custom_config="$2"
        shift 2
        ;;
      *)
        echo "Unknown argument: $1" >&2
        return 1
        ;;
    esac
  done

  # Resolve local wg0.conf
  local local_wg_conf=""
  if [[ -n "$custom_config" ]]; then
    local_wg_conf="$custom_config"
  else
    # Try multiple standard locations in the repo
    for path in "$script_dir/../configs/$SERVER_ALIAS/wg0.conf" "$script_dir/../servers/$SERVER_ALIAS/wg0.conf"; do
      if [[ -f "$path" ]]; then
        local_wg_conf="$path"
        break
      fi
    done
  fi

  if [[ -z "$local_wg_conf" || ! -f "$local_wg_conf" ]]; then
    echo "Error: Local wg0.conf not found for server $SERVER_ALIAS." >&2
    echo "Please place it at configs/$SERVER_ALIAS/wg0.conf or use --config <path>" >&2
    return 1
  fi

  echo "Using local WireGuard config: $local_wg_conf"

  # Setup SSH options
  local ssh_opts=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null)
  if [[ -n "$SERVER_SSH_KEY" ]]; then
    local expanded_key="${SERVER_SSH_KEY/#\~/$HOME}"
    ssh_opts+=(-i "$expanded_key")
  fi

  if [[ "$dry_run" == "true" ]]; then
    echo "[DRY RUN] Would SSH into root@$PUBLIC_IP"
    echo "[DRY RUN] Would scan for partitions, mount, upload $local_wg_conf to /etc/wireguard/wg0.conf"
    echo "[DRY RUN] Would unmount partition and trigger reboot."
    return 0
  fi

  # Step 1: SSH in and find/mount root filesystem containing /etc/wireguard
  echo "Connecting to root@$PUBLIC_IP in rescue mode..."
  echo "Scanning for partition containing /etc/wireguard..."

  local remote_output
  remote_output=$(ssh "${ssh_opts[@]}" root@"$PUBLIC_IP" bash -s << 'EOF' 2>/dev/null
    mkdir -p /mnt/root
    mounted_dev=""

    # Try standard RAID arrays first
    for dev in /dev/md/2 /dev/md2 /dev/md/1 /dev/md1 /dev/md0; do
      if [ -b "$dev" ]; then
        if mount "$dev" /mnt/root 2>/dev/null; then
          if [ -d /mnt/root/etc/wireguard ]; then
            mounted_dev="$dev"
            break
          fi
          umount /mnt/root
        fi
      fi
    done

    # Try standard partitions next
    if [ -z "$mounted_dev" ]; then
      for dev in /dev/sda2 /dev/sdb2 /dev/nvme0n1p2 /dev/nvme1n1p2 /dev/sda3 /dev/nvme0n1p3; do
        if [ -b "$dev" ]; then
          if mount "$dev" /mnt/root 2>/dev/null; then
            if [ -d /mnt/root/etc/wireguard ]; then
              mounted_dev="$dev"
              break
            fi
            umount /mnt/root
          fi
        fi
      done
    fi

    if [ -n "$mounted_dev" ]; then
      echo "SUCCESS_MOUNTED:$mounted_dev"
    else
      echo "FAILED_TO_MOUNT"
      exit 1
    fi
EOF
  )

  if [[ $? -ne 0 || "$remote_output" != *"SUCCESS_MOUNTED"* ]]; then
    echo "Error: Failed to find or mount the partition containing /etc/wireguard on the remote server." >&2
    return 1
  fi

  local mounted_partition
  mounted_partition=$(echo "$remote_output" | grep "SUCCESS_MOUNTED:" | cut -d':' -f2)
  echo "Successfully mounted root partition: $mounted_partition at /mnt/root"

  # Step 2: Upload new wg0.conf
  echo "Writing new wg0.conf to remote server..."
  cat "$local_wg_conf" | ssh "${ssh_opts[@]}" root@"$PUBLIC_IP" "cat > /mnt/root/etc/wireguard/wg0.conf"
  if [[ $? -ne 0 ]]; then
    echo "Error: Failed to write wg0.conf." >&2
    # Cleanup mount before returning
    ssh "${ssh_opts[@]}" root@"$PUBLIC_IP" "umount /mnt/root" &>/dev/null
    return 1
  fi
  echo "WireGuard config successfully updated."

  # Step 3: Unmount and Reboot
  if [[ "$force" == "false" ]]; then
    echo -n "Ready to reboot back into normal OS? (y/N): "
    local confirm
    read -r confirm
    if [[ ! "$confirm" =~ ^[yY](es)?$ ]]; then
      echo "Skipping reboot. The partition remains mounted at /mnt/root."
      return 0
    fi
  fi

  echo "Unmounting partition and rebooting server..."
  ssh "${ssh_opts[@]}" root@"$PUBLIC_IP" "umount /mnt/root && reboot"
  echo "Reboot command sent. The server should be back online in a few minutes."
}

# Run
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  if [[ $# -eq 0 ]]; then
    _run_wg_repair
  else
    _run_wg_repair "$@"
  fi
else
  _run_wg_repair "$@"
  exit $?
fi
unset -f _run_wg_repair
