#!/usr/bin/env bash
# tools/network-diag.sh — Runs network diagnostic tools from the local machine

_run_network_diag() {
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

  local run_mtr=true
  local dry_run=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --no-mtr)
        run_mtr=false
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

  echo "========================================================"
  echo "  Network Diagnostics for $SERVER_ALIAS"
  echo "========================================================"
  echo "Public IP: $PUBLIC_IP"
  [[ -n "$WG_IP" ]] && echo "WireGuard IP: $WG_IP"
  echo "--------------------------------------------------------"

  if [[ "$dry_run" == "true" ]]; then
    echo "[DRY RUN] Would ping $PUBLIC_IP"
    [[ -n "$WG_IP" ]] && echo "[DRY RUN] Would ping $WG_IP"
    [[ "$run_mtr" == "true" ]] && echo "[DRY RUN] Would run mtr report for $PUBLIC_IP"
    echo "[DRY RUN] Would check local routing and WireGuard handshake"
    return 0
  fi

  # 1. Ping Public IP
  echo "1. Pinging Public IP ($PUBLIC_IP)..."
  if ping -c 3 -W 3 "$PUBLIC_IP" &>/dev/null; then
    echo -e "   Status: \e[32mREACHABLE\e[0m"
  else
    echo -e "   Status: \e[31mUNREACHABLE\e[0m"
  fi

  # 2. Ping WireGuard IP
  if [[ -n "$WG_IP" ]]; then
    echo ""
    echo "2. Pinging WireGuard IP ($WG_IP)..."
    if ping -c 3 -W 3 "$WG_IP" &>/dev/null; then
      echo -e "   Status: \e[32mREACHABLE\e[0m"
    else
      echo -e "   Status: \e[31mUNREACHABLE\e[0m"
    fi
  fi

  # 3. Check Local WireGuard Handshakes
  if command -v wg &>/dev/null; then
    echo ""
    echo "3. Checking local WireGuard handshakes..."
    local wg_status
    wg_status=$(wg show 2>/dev/null)
    if [[ -n "$wg_status" ]]; then
      # Print peers associated with target IP if possible
      local peer_match
      peer_match=$(echo "$wg_status" | grep -B 3 -A 4 "$WG_IP" 2>/dev/null)
      if [[ -n "$peer_match" ]]; then
        echo "$peer_match"
      else
        echo "WireGuard interface is active, but no peer matches $WG_IP."
        echo "Active interfaces: $(echo "$wg_status" | grep interface | cut -d':' -f2)"
      fi
    else
      echo "No active local WireGuard interfaces found (are you root?)."
    fi
  fi

  # 4. Route check
  echo ""
  echo "4. Local Routing Table Check:"
  if command -v ip &>/dev/null; then
    ip route get "$PUBLIC_IP" 2>/dev/null || route -n 2>/dev/null | grep "$PUBLIC_IP"
  else
    netstat -rn 2>/dev/null
  fi

  # 5. MTR report
  if [[ "$run_mtr" == "true" ]]; then
    echo ""
    echo "5. Running MTR trace to $PUBLIC_IP (this may take a moment)..."
    if command -v mtr &>/dev/null; then
      mtr --report --report-cycles 5 "$PUBLIC_IP"
    else
      echo "mtr command not found. Falling back to traceroute..."
      if command -v traceroute &>/dev/null; then
        traceroute "$PUBLIC_IP"
      else
        traceroute6 "$PUBLIC_IP" 2>/dev/null || echo "Neither mtr nor traceroute found."
      fi
    fi
  fi
  echo "========================================================"
}

# Run
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  if [[ $# -eq 0 ]]; then
    _run_network_diag
  else
    _run_network_diag "$@"
  fi
else
  _run_network_diag "$@"
  exit $?
fi
unset -f _run_network_diag
