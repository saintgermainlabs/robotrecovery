#!/usr/bin/env bash
# use-physical-server.sh — Sourced to load server context into the current shell

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  echo "Error: This script must be sourced, not run directly." >&2
  echo "Run: source use-physical-server.sh [server-alias]" >&2
  exit 1
fi

_load_physical_server() {
  local script_dir
  script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  local conf_file="${USE_PHYSICAL_SERVER_CONF:-$script_dir/servers/physical-servers.conf}"

  if [[ ! -f "$conf_file" ]]; then
    echo "Error: Configuration file not found at $conf_file" >&2
    return 1
  fi

  # Declare local associative array inside function for compatibility
  declare -A SERVERS

  # Parse config file line-by-line
  local current_section=""
  while IFS= read -r line || [[ -n "$line" ]]; do
    # Strip comments and trim whitespace
    line=$(echo "$line" | sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
    [[ -z "$line" ]] && continue

    if [[ "$line" =~ ^\[(.*)\]$ ]]; then
      current_section="${BASH_REMATCH[1]}"
      SERVERS["$current_section"]=""
    elif [[ -n "$current_section" ]]; then
      if [[ -z "${SERVERS[$current_section]}" ]]; then
        SERVERS["$current_section"]="$line"
      else
        SERVERS["$current_section"]="${SERVERS[$current_section]}"$'\n'"$line"
      fi
    fi
  done < "$conf_file"

  if [[ ${#SERVERS[@]} -eq 0 ]]; then
    echo "Error: No servers found in config file." >&2
    return 1
  fi

  # Determine chosen alias
  local chosen_alias=""
  if [[ -n "$1" ]]; then
    if [[ -n "${SERVERS[$1]}" ]]; then
      chosen_alias="$1"
    else
      echo "Error: Server alias '$1' not found in config." >&2
      return 1
    fi
  else
    # Interactive pick
    if command -v fzf &>/dev/null; then
      local choices=""
      for key in "${!SERVERS[@]}"; do
        local desc=""
        while IFS= read -r line; do
          if [[ "$line" =~ ^SERVER_DESC=(.*)$ ]]; then
            desc="${BASH_REMATCH[1]}"
            desc=$(echo "$desc" | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//")
          fi
        done <<< "${SERVERS[$key]}"
        choices+="$key | $desc"$'\n'
      done
      choices="${choices%$'\n'}"
      local selection
      selection=$(echo "$choices" | fzf --prompt="Select Server: " --height=10 --reverse)
      if [[ -z "$selection" ]]; then
        echo "Cancelled."
        return 0
      fi
      chosen_alias=$(echo "$selection" | cut -d '|' -f 1 | sed -e 's/[[:space:]]*$//')
    else
      # Numbered fallback menu
      local -a aliases
      local i=1
      echo "Available physical servers:"
      for key in "${!SERVERS[@]}"; do
        aliases[i]="$key"
        local desc=""
        while IFS= read -r line; do
          if [[ "$line" =~ ^SERVER_DESC=(.*)$ ]]; then
            desc="${BASH_REMATCH[1]}"
            desc=$(echo "$desc" | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//")
          fi
        done <<< "${SERVERS[$key]}"
        echo "  $i) $key - $desc"
        ((i++))
      done
      echo -n "Select server number (1-$((i-1))): "
      local choice
      read -r choice
      if [[ -z "$choice" ]]; then
        echo "Cancelled."
        return 0
      fi
      if [[ ! "$choice" =~ ^[0-9]+$ ]] || (( choice < 1 || choice >= i )); then
        echo "Error: Invalid choice." >&2
        return 1
      fi
      chosen_alias="${aliases[choice]}"
    fi
  fi

  if [[ -z "$chosen_alias" ]]; then
    echo "Error: No server selected." >&2
    return 1
  fi

  # Unload existing server context variables
  unset SERVER_ALIAS PUBLIC_IP ROBOT_USER ROBOT_PASS SERVER_DESC SERVER_NUMBER SERVER_SSH_KEY RESCUE_SSH_KEY_FP OOB_TYPE WG_IP VAULT_UNSEAL_KEYS_REF server_ssh server_robot server_oob
  if command -v compgen &>/dev/null; then
    for var in $(compgen -v); do
      if [[ "$var" =~ ^(DRIVE_|NIC_) ]]; then
        unset "$var"
      fi
    done
  fi

  # Export variables from the chosen server block
  export SERVER_ALIAS="$chosen_alias"
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    if [[ "$line" =~ ^([^=]+)=(.*)$ ]]; then
      local key="${BASH_REMATCH[1]}"
      local val="${BASH_REMATCH[2]}"
      val=$(echo "$val" | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//")
      export "$key"="$val"
    fi
  done <<< "${SERVERS[$chosen_alias]}"

  # Set convenience variables
  export server_ssh="root@${PUBLIC_IP}"
  if [[ "$OOB_TYPE" == "hetzner-robot" ]]; then
    export server_robot="https://robot.your-server.de/server/${SERVER_NUMBER}"
  else
    export server_oob="${OOB_URL:-}"
  fi

  # Print premium summary table
  echo "--------------------------------------------------------"
  echo "  Loaded Server Context: $SERVER_ALIAS"
  echo "--------------------------------------------------------"
  printf "  %-20s %s\n" "Description:" "${SERVER_DESC:-N/A}"
  printf "  %-20s %s\n" "Public IP:" "${PUBLIC_IP:-N/A}"
  printf "  %-20s %s\n" "Robot Server #:" "${SERVER_NUMBER:-N/A}"
  printf "  %-20s %s\n" "SSH Key File:" "${SERVER_SSH_KEY:-N/A}"
  printf "  %-20s %s\n" "Rescue Key FP:" "${RESCUE_SSH_KEY_FP:-N/A}"
  printf "  %-20s %s\n" "Out-of-band Type:" "${OOB_TYPE:-N/A}"
  [[ -n "$WG_IP" ]] && printf "  %-20s %s\n" "WireGuard IP:" "$WG_IP"
  echo "--------------------------------------------------------"
}

_load_physical_server "$@"
unset -f _load_physical_server
