#!/usr/bin/env bash
# tools/firewall-unlock.sh — Temporarily allows your current IP on the Hetzner switch firewall

_run_firewall_unlock() {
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

  local custom_ip=""
  local disable=false
  local dry_run=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --ip)
        custom_ip="$2"
        shift 2
        ;;
      --disable)
        disable=true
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

  # Helper function to URL encode values
  url_encode() {
    local l="${#1}"
    for (( i = 0 ; i < l ; i++ )); do
      local c="${1:i:1}"
      case "$c" in
        [a-zA-Z0-9.~_-]) printf '%s' "$c" ;;
        *) printf '%%%02X' "'$c" ;;
      esac
    done
  }

  if [[ "$disable" == "true" ]]; then
    echo "Disabling Hetzner switch-level firewall for $SERVER_ALIAS..."
    if [[ "$dry_run" == "true" ]]; then
      echo "[DRY RUN] Would call API: POST /firewall/${PUBLIC_IP} with data: status=disabled"
      return 0
    fi

    local disable_resp
    disable_resp=$(robot_api DELETE "/firewall/${PUBLIC_IP}")
    if [[ $? -ne 0 ]]; then
      echo "Failed to disable firewall." >&2
      return 1
    fi
    echo "Firewall successfully disabled."
    return 0
  fi

  # Resolve public IP
  local my_ip="$custom_ip"
  if [[ -z "$my_ip" ]]; then
    echo "Resolving current public IP..."
    for url in "https://icanhazip.com" "https://ifconfig.me" "https://api.ipify.org"; do
      my_ip=$(curl -s --connect-timeout 5 "$url" | tr -d '[:space:]')
      if [[ "$my_ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        break
      fi
    done
  fi

  if [[ ! "$my_ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Error: Could not resolve a valid local public IPv4 address." >&2
    echo "Please specify one manually with --ip <your-ip>." >&2
    return 1
  fi

  echo "Your IP: $my_ip"
  echo "Fetching current firewall rules for $SERVER_ALIAS..."

  if [[ "$dry_run" == "true" ]]; then
    echo "[DRY RUN] Would call API: GET /firewall/${PUBLIC_IP}"
    echo "[DRY RUN] Would append allowlist rules for $my_ip and call POST /firewall/${PUBLIC_IP}"
    return 0
  fi

  local status_resp
  status_resp=$(robot_api GET "/firewall/${PUBLIC_IP}")
  if [[ $? -ne 0 ]]; then
    echo "Failed to fetch current firewall status." >&2
    return 1
  fi

  local existing_rules
  existing_rules=$(echo "$status_resp" | jq '.firewall.rules.input // []')

  # Prepend new allow TCP and UDP rules to existing input rules list
  local new_rules_json
  new_rules_json=$(jq -n \
    --arg ip "$my_ip" \
    --argjson existing "$existing_rules" \
    '
    [
      {
        "name": "Temp Allow TCP",
        "ip_version": "ipv4",
        "src_ip": $ip,
        "protocol": "tcp",
        "action": "accept"
      },
      {
        "name": "Temp Allow UDP",
        "ip_version": "ipv4",
        "src_ip": $ip,
        "protocol": "udp",
        "action": "accept"
      }
    ] + $existing
    | .[0:10]
    ')

  # Construct URL-encoded POST payload
  local post_data="status=active"
  local filter_ipv6
  filter_ipv6=$(echo "$status_resp" | jq -r '.firewall.filter_ipv6 // "false"')
  local whitelist_hos
  whitelist_hos=$(echo "$status_resp" | jq -r '.firewall.whitelist_hos // "false"')
  post_data+="&filter_ipv6=${filter_ipv6}&whitelist_hos=${whitelist_hos}"

  # Input rules
  local count
  count=$(echo "$new_rules_json" | jq '. | length')
  for ((i=0; i<count; i++)); do
    local rule
    rule=$(echo "$new_rules_json" | jq -c ".[$i]")
    local name
    name=$(echo "$rule" | jq -r '.name // empty')
    local ip_version
    ip_version=$(echo "$rule" | jq -r '.ip_version // "ipv4"')
    local src_ip
    src_ip=$(echo "$rule" | jq -r '.src_ip // empty')
    local dst_ip
    dst_ip=$(echo "$rule" | jq -r '.dst_ip // empty')
    local src_port
    src_port=$(echo "$rule" | jq -r '.src_port // empty')
    local dst_port
    dst_port=$(echo "$rule" | jq -r '.dst_port // empty')
    local protocol
    protocol=$(echo "$rule" | jq -r '.protocol // empty')
    local action
    action=$(echo "$rule" | jq -r '.action // "accept"')

    [[ -n "$name" ]] && post_data+="&rules[input][$i][name]=$(url_encode "$name")"
    [[ -n "$ip_version" ]] && post_data+="&rules[input][$i][ip_version]=$(url_encode "$ip_version")"
    [[ -n "$src_ip" ]] && post_data+="&rules[input][$i][src_ip]=$(url_encode "$src_ip")"
    [[ -n "$dst_ip" ]] && post_data+="&rules[input][$i][dst_ip]=$(url_encode "$dst_ip")"
    [[ -n "$src_port" ]] && post_data+="&rules[input][$i][src_port]=$(url_encode "$src_port")"
    [[ -n "$dst_port" ]] && post_data+="&rules[input][$i][dst_port]=$(url_encode "$dst_port")"
    [[ -n "$protocol" ]] && post_data+="&rules[input][$i][protocol]=$(url_encode "$protocol")"
    [[ -n "$action" ]] && post_data+="&rules[input][$i][action]=$(url_encode "$action")"
  done

  # Output rules (preserve existing)
  local existing_output_rules
  existing_output_rules=$(echo "$status_resp" | jq '.firewall.rules.output // []')
  local out_count
  out_count=$(echo "$existing_output_rules" | jq '. | length')
  for ((i=0; i<out_count; i++)); do
    local rule
    rule=$(echo "$existing_output_rules" | jq -c ".[$i]")
    local name
    name=$(echo "$rule" | jq -r '.name // empty')
    local ip_version
    ip_version=$(echo "$rule" | jq -r '.ip_version // "ipv4"')
    local src_ip
    src_ip=$(echo "$rule" | jq -r '.src_ip // empty')
    local dst_ip
    dst_ip=$(echo "$rule" | jq -r '.dst_ip // empty')
    local src_port
    src_port=$(echo "$rule" | jq -r '.src_port // empty')
    local dst_port
    dst_port=$(echo "$rule" | jq -r '.dst_port // empty')
    local protocol
    protocol=$(echo "$rule" | jq -r '.protocol // empty')
    local action
    action=$(echo "$rule" | jq -r '.action // "accept"')

    [[ -n "$name" ]] && post_data+="&rules[output][$i][name]=$(url_encode "$name")"
    [[ -n "$ip_version" ]] && post_data+="&rules[output][$i][ip_version]=$(url_encode "$ip_version")"
    [[ -n "$src_ip" ]] && post_data+="&rules[output][$i][src_ip]=$(url_encode "$src_ip")"
    [[ -n "$dst_ip" ]] && post_data+="&rules[output][$i][dst_ip]=$(url_encode "$dst_ip")"
    [[ -n "$src_port" ]] && post_data+="&rules[output][$i][src_port]=$(url_encode "$src_port")"
    [[ -n "$dst_port" ]] && post_data+="&rules[output][$i][dst_port]=$(url_encode "$dst_port")"
    [[ -n "$protocol" ]] && post_data+="&rules[output][$i][protocol]=$(url_encode "$protocol")"
    [[ -n "$action" ]] && post_data+="&rules[output][$i][action]=$(url_encode "$action")"
  done

  echo "Sending updated firewall rules to Hetzner..."
  local update_resp
  update_resp=$(robot_api POST "/firewall/${PUBLIC_IP}" "$post_data")
  if [[ $? -ne 0 ]]; then
    echo "Error: Failed to update firewall rules." >&2
    return 1
  fi

  echo "Successfully unlocked! Temporary rules added for IP $my_ip."
}

# Run
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  if [[ $# -eq 0 ]]; then
    _run_firewall_unlock
  else
    _run_firewall_unlock "$@"
  fi
else
  _run_firewall_unlock "$@"
  exit $?
fi
unset -f _run_firewall_unlock
