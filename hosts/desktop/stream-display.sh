# Switches the desktop's own monitor off while Moonlight streams, and back on.
# Sunshine creates the virtual monitor (portal_virtual_display); with the real one
# off it is the only display. The systemd user unit `stream-display` runs `blank`,
# `watch` and `restore`, so the monitor comes back however the stream ends.

unit=stream-display.service
sunshine_video_port=47998
idle_limit=300 # seconds without a client before locking and restoring

# SSH sessions do not always have these.
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}"

screensaver() {
  gdbus call --session --timeout 10 --dest org.gnome.ScreenSaver \
    --object-path /org/gnome/ScreenSaver --method "org.gnome.ScreenSaver.$1"
}

is_locked() { [[ "$(screensaver GetActive)" == "(true,)" ]]; }

# 0 is on, 3 is off.
power_save() {
  gdbus call --session --timeout 10 --dest org.gnome.Mutter.DisplayConfig \
    --object-path /org/gnome/Mutter/DisplayConfig \
    --method org.freedesktop.DBus.Properties.Set \
    org.gnome.Mutter.DisplayConfig PowerSaveMode "<int32 $1>" >/dev/null
}

monitor_power() { /run/wrappers/bin/sudo -n "$MONITOR_POWER" "$1"; }

# Sunshine binds its video port only while a client is streaming.
client_connected() {
  local port
  port=$(printf '%04X' "$sunshine_video_port")
  awk -v port="$port" '$2 ~ ":" port "$" { found = 1 } END { exit !found }' \
    /proc/net/udp /proc/net/udp6
}

case "${1:-}" in
start)
  # GNOME refuses screen capture while the session is locked.
  if is_locked; then
    echo "The desktop is locked. Unlock it, or run 'stream-display unlock' over SSH." >&2
    exit 1
  fi
  systemctl --user restart "$unit"
  ;;
stop)
  systemctl --user stop "$unit"
  ;;
hold)
  # Sunshine ends the session when this returns.
  while systemctl --user --quiet is-active "$unit"; do sleep 2; done
  ;;
reset)
  systemctl --user stop "$unit" || true
  monitor_power on
  power_save 0
  ;;
unlock)
  loginctl unlock-session "$(loginctl show-user "$(id -un)" --property=Display --value)"
  ;;
blank)
  monitor_power off
  # Mutter leaves the output of a monitor it dropped running, so the monitor would
  # keep the last frame. Power save turns every output off; waking skips that one.
  power_save 3
  sleep 1
  power_save 0
  ;;
watch)
  idle=0
  while ((idle < idle_limit)); do
    sleep 5
    if client_connected; then idle=0; else idle=$((idle + 5)); fi
  done
  echo "No client for $idle_limit s: locking and restoring the monitor."
  screensaver Lock >/dev/null || loginctl lock-session
  ;;
restore)
  monitor_power on || true
  power_save 0 || true
  ;;
*)
  echo "usage: stream-display start|stop|reset|unlock" >&2
  exit 2
  ;;
esac
