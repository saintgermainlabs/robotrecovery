#!/usr/bin/env bash
# tools/vault-unseal.sh — Runs Vault unseal remotely, fetching keys from 1Password or arguments

_run_vault_unseal() {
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

  local -a keys=()
  local use_op=true
  local dry_run=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --key)
        keys+=("$2")
        shift 2
        ;;
      --no-op)
        use_op=false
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

  # Try fetching from 1Password if no keys provided via args
  if [[ ${#keys[@]} -eq 0 && "$use_op" == "true" ]]; then
    if [[ -n "$VAULT_UNSEAL_KEYS_REF" ]]; then
      if command -v op &>/dev/null; then
        echo "Fetching unseal keys from 1Password reference: $VAULT_UNSEAL_KEYS_REF..."
        local op_output
        op_output=$(op read "$VAULT_UNSEAL_KEYS_REF" 2>/dev/null)
        if [[ $? -eq 0 && -n "$op_output" ]]; then
          # Split by newline or commas
          while IFS= read -r line; do
            # Trim whitespace
            line=$(echo "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
            if [[ -n "$line" ]]; then
              # Also handle comma-separated lines
              IFS=',' read -ra split_keys <<< "$line"
              for k in "${split_keys[@]}"; do
                k=$(echo "$k" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
                [[ -n "$k" ]] && keys+=("$k")
              done
            fi
          done <<< "$op_output"
        else
          echo "Warning: Failed to fetch from 1Password." >&2
        fi
      else
        echo "Warning: VAULT_UNSEAL_KEYS_REF configured, but 'op' CLI not found." >&2
      fi
    fi
  fi

  # Fallback to manual entry if no keys found
  if [[ ${#keys[@]} -eq 0 ]]; then
    echo "No unseal keys found."
    echo "Please enter your unseal keys (leave blank and press Enter when finished):"
    local i=1
    while true; do
      echo -n "Key $i: "
      local entered_key
      read -s -r entered_key
      echo "" # Print newline since read -s hides it
      if [[ -z "$entered_key" ]]; then
        break
      fi
      keys+=("$entered_key")
      ((i++))
    done
  fi

  if [[ ${#keys[@]} -eq 0 ]]; then
    echo "Error: No unseal keys provided. Aborting." >&2
    return 1
  fi

  echo "Ready to unseal Vault with ${#keys[@]} keys."

  # Setup SSH options
  local ssh_opts=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null)
  if [[ -n "$SERVER_SSH_KEY" ]]; then
    local expanded_key="${SERVER_SSH_KEY/#\~/$HOME}"
    ssh_opts+=(-i "$expanded_key")
  fi

  # Determine target host
  local target_host="$PUBLIC_IP"
  if [[ -n "$WG_IP" ]]; then
    # Test if WG_IP is reachable, fallback to public IP
    if ping -c 1 -W 2 "$WG_IP" &>/dev/null; then
      target_host="$WG_IP"
    fi
  fi

  echo "Connecting to root@$target_host..."

  for k in "${keys[@]}"; do
    if [[ "$dry_run" == "true" ]]; then
      # Mask the key for dry run safety
      local masked="${k:0:6}..."
      echo "[DRY RUN] Would run: ssh root@$target_host 'vault operator unseal <masked:$masked>'"
    else
      # Run the unseal command on the remote server
      ssh "${ssh_opts[@]}" root@"$target_host" "vault operator unseal '$k'"
      if [[ $? -ne 0 ]]; then
        echo "Warning: Unseal key failed or returned an error." >&2
      fi
    fi
  done

  echo "Vault unseal commands completed."
}

# Run
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  if [[ $# -eq 0 ]]; then
    _run_vault_unseal
  else
    _run_vault_unseal "$@"
  fi
else
  _run_vault_unseal "$@"
  exit $?
fi
unset -f _run_vault_unseal
