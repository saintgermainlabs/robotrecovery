#!/usr/bin/env bash
# lib/robot-auth.sh — Handles all Hetzner Robot API interactions

robot_api() {
  local method="$1"
  local path="$2"
  local data="${3:-}"

  # Source .env if credentials are not in environment
  if [[ -z "$ROBOT_USER" || -z "$ROBOT_PASS" ]]; then
    local lib_dir
    lib_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
    if [[ -f "$lib_dir/../.env" ]]; then
      # shellcheck source=.env
      source "$lib_dir/../.env"
    fi
  fi

  if [[ -z "$ROBOT_USER" ]]; then
    echo "Error: ROBOT_USER is not set." >&2
    return 1
  fi

  local pass="$ROBOT_PASS"
  if [[ "$pass" =~ ^op:// ]]; then
    if ! command -v op &>/dev/null; then
      echo "Error: ROBOT_PASS is a 1Password reference ($pass), but the 'op' CLI is not installed/authenticated." >&2
      return 1
    fi
    pass=$(op read "$pass")
    if [[ $? -ne 0 || -z "$pass" ]]; then
      echo "Error: Failed to fetch password from 1Password reference '$ROBOT_PASS'." >&2
      return 1
    fi
  fi

  if [[ -z "$pass" ]]; then
    echo "Error: ROBOT_PASS is not set." >&2
    return 1
  fi

  local url="https://robot-ws.your-server.de${path}"
  local response_file
  response_file=$(mktemp)
  local http_status

  if [[ "$method" == "POST" ]]; then
    http_status=$(curl -s -u "${ROBOT_USER}:${pass}" \
      -X POST \
      -H "Content-Type: application/x-www-form-urlencoded" \
      -d "$data" \
      -w "%{http_code}" \
      -o "$response_file" \
      "$url")
  elif [[ "$method" == "DELETE" ]]; then
    http_status=$(curl -s -u "${ROBOT_USER}:${pass}" \
      -X DELETE \
      -w "%{http_code}" \
      -o "$response_file" \
      "$url")
  else
    http_status=$(curl -s -u "${ROBOT_USER}:${pass}" \
      -X GET \
      -w "%{http_code}" \
      -o "$response_file" \
      "$url")
  fi

  local response
  response=$(cat "$response_file")
  rm -f "$response_file"

  if [[ "$http_status" -lt 200 || "$http_status" -ge 300 ]]; then
    echo "Error: API request to $path failed with status $http_status" >&2
    echo "Response: $response" >&2
    return 1
  fi

  echo "$response"
}
