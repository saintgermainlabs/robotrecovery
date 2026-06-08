#!/usr/bin/env bash
# tools/snapshot-backup.sh — Backs up Vault raft snapshot to Hetzner Storage Box

_run_snapshot_backup() {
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

  local storage_user="${STORAGE_BOX_USER:-}"
  local storage_path="${STORAGE_BOX_PATH:-/}"
  local local_download=false
  local dry_run=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --user)
        storage_user="$2"
        shift 2
        ;;
      --path)
        storage_path="$2"
        shift 2
        ;;
      --local)
        local_download=true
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

  # Fallback: prompt for user if empty
  if [[ -z "$storage_user" && "$local_download" == "false" ]]; then
    echo -n "Enter Hetzner Storage Box Username (e.g. sb123456) [or leave blank for local download]: "
    read -r storage_user
    if [[ -z "$storage_user" ]]; then
      local_download=true
    fi
  fi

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

  local timestamp
  timestamp=$(date +%Y%m%d_%H%M%S)
  local remote_file="/tmp/vault_${SERVER_ALIAS}_${timestamp}.snapshot"

  echo "Saving Vault raft snapshot to $remote_file on $SERVER_ALIAS..."
  
  if [[ "$dry_run" == "true" ]]; then
    echo "[DRY RUN] Would run: ssh root@$target_host 'vault operator raft snapshot save $remote_file'"
    if [[ "$local_download" == "true" ]]; then
      echo "[DRY RUN] Would download snapshot locally to ./vault_${SERVER_ALIAS}_${timestamp}.snapshot"
    else
      echo "[DRY RUN] Would run: ssh root@$target_host 'rsync -e \"ssh -p 23\" -avz $remote_file ${storage_user}@${storage_user}.your-storagebox.de:${storage_path}/'"
    fi
    echo "[DRY RUN] Would run: ssh root@$target_host 'rm -f $remote_file'"
    return 0
  fi

  # Run remote snapshot save
  ssh "${ssh_opts[@]}" root@"$target_host" "vault operator raft snapshot save $remote_file"
  if [[ $? -ne 0 ]]; then
    echo "Error: Failed to save Vault raft snapshot. Verify that Vault is unsealed and running." >&2
    return 1
  fi
  echo "Snapshot saved successfully on server."

  if [[ "$local_download" == "true" ]]; then
    local local_file="./vault_${SERVER_ALIAS}_${timestamp}.snapshot"
    echo "Downloading snapshot to $local_file..."
    scp "${ssh_opts[@]}" root@"$target_host":"$remote_file" "$local_file"
    if [[ $? -eq 0 ]]; then
      echo "Downloaded backup to $local_file."
      # Cleanup remote file
      ssh "${ssh_opts[@]}" root@"$target_host" "rm -f $remote_file"
    else
      echo "Error: Download failed. Remote backup file left at $remote_file." >&2
      return 1
    fi
  else
    echo "Rsyncing snapshot to Hetzner Storage Box ${storage_user}.your-storagebox.de:${storage_path}..."
    ssh "${ssh_opts[@]}" root@"$target_host" "rsync -e 'ssh -p 23' -avz $remote_file ${storage_user}@${storage_user}.your-storagebox.de:${storage_path}/ && rm -f $remote_file"
    if [[ $? -eq 0 ]]; then
      echo "Backup successfully uploaded and cleaned up from server."
    else
      echo "Error: Rsync failed. Remote backup file left at $remote_file." >&2
      return 1
    fi
  fi
}

# Run
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  if [[ $# -eq 0 ]]; then
    _run_snapshot_backup
  else
    _run_snapshot_backup "$@"
  fi
else
  _run_snapshot_backup "$@"
  exit $?
fi
unset -f _run_snapshot_backup
