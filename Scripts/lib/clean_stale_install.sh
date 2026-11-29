# Only a process executing the selected bundle is eligible for graceful shutdown.
katikati_pids_at() {
  /bin/ps -axww -o pid=,comm= | awk -v executable="$1" '
    { pid = $1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/, ""); if ($0 == executable) print pid }
  '
}

stop_katikati_at() {
  local executable="$1" pid attempt
  for pid in $(katikati_pids_at "$executable"); do
    [[ "$(/bin/ps -p "$pid" -o comm= | sed 's/^ *//')" == "$executable" ]] || continue
    kill -TERM "$pid" 2>/dev/null || true
  done
  for attempt in $(seq 1 25); do
    [[ -n "$(katikati_pids_at "$executable")" ]] || return 0
    sleep 0.2
  done
  echo "KatiKati did not quit. Installation stopped before replacing $executable." >&2
  return 1
}

# Caller passes a private staging directory beside the destination so the moves are same-volume.
replace_verified_katikati() {
  local incoming="$1" destination="$2" previous="$3"
  /usr/bin/codesign --verify --strict "$incoming" || return 1
  if [[ -e "$destination" || -L "$destination" ]]; then
    [[ -d "$destination" && ! -L "$destination" && ! -e "$previous" ]] || return 1
    mv "$destination" "$previous" || return 1
  fi
  if ! mv "$incoming" "$destination"; then
    if [[ -d "$previous" && ! -e "$destination" ]]; then
      mv "$previous" "$destination" || echo "Previous app remains available at $previous" >&2
    fi
    return 1
  fi
}
