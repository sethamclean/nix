# Switches the desktop's own monitor off while Moonlight streams, and back on.
# Sunshine creates the virtual monitor (portal_virtual_display); with the real one
# off it is the only display. The systemd user unit `stream-display` runs `blank`,
# `watch` and `restore`, so the monitor comes back however the stream ends.

unit=stream-display.service
sunshine_video_port=47998
idle_limit=300 # seconds without a client before locking and restoring
sunshine_port=47989
unlock_limit=8 # seconds GNOME gets to take the lock screen away
silent_limit=60 # seconds Sunshine may run without answering before `guard` acts

# SSH sessions do not always have these.
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}"

screensaver() {
  gdbus call --session --timeout 10 --dest org.gnome.ScreenSaver \
    --object-path /org/gnome/ScreenSaver --method "org.gnome.ScreenSaver.$1"
}

lock_screen_active() { [[ "$(screensaver GetActive)" == "(true,)" ]]; }

desktop_session() { loginctl show-user "$(id -un)" --property=Display --value; }

# GNOME draws the lock screen in and out. Without a monitor it can stop halfway: then only
# LockedHint says that the session is locked, and capture is refused all the same.
is_locked() {
  lock_screen_active ||
    [[ "$(loginctl show-session "$(desktop_session)" --property=LockedHint --value)" == yes ]]
}

# Does not wait for LockedHint: without a monitor it stays until the virtual one is there.
unlock() {
  local try
  loginctl unlock-session "$(desktop_session)"
  for ((try = 0; try < unlock_limit; try++)); do
    sleep 1
    if ! lock_screen_active; then return 0; fi
  done
  return 1
}

# GNOME refuses screen capture while the session is locked. Only a paired client gets
# here, and it controls the desktop anyway, so it may pass the lock screen.
unlock_if_locked() {
  if ! is_locked; then return 0; fi
  echo "The desktop is locked: unlocking it for the stream."
  if ! unlock; then
    echo "The desktop is still locked. Unlock it at the desk." >&2
    exit 1
  fi
}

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

# Sunshine listens only once it can capture the screen. 0A is LISTEN.
sunshine_answers() {
  local port
  port=$(printf '%04X' "$sunshine_port")
  awk -v port="$port" '$2 ~ ":" port "$" && $4 == "0A" { found = 1 } END { exit !found }' \
    /proc/net/tcp /proc/net/tcp6
}

# The kernel says the monitor is plugged in, and GNOME does not have it. It happens when
# the event that tells GNOME is lost, as when udev hangs because memory is full.
monitor_lost() {
  local state
  grep -qx connected /sys/class/drm/card*-"$CONNECTOR"/status || return 1
  state=$(gdbus call --session --timeout 10 --dest org.gnome.Mutter.DisplayConfig \
    --object-path /org/gnome/Mutter/DisplayConfig \
    --method org.gnome.Mutter.DisplayConfig.GetCurrentState) || return 1
  [[ "$state" != *"'$CONNECTOR'"* ]]
}

# Plugs the monitor out and in again, which sends that event once more.
find_monitor() {
  local try
  for try in 1 2 3; do
    monitor_lost || return 0
    echo "GNOME has lost the monitor on $CONNECTOR: plugging it in again ($try)."
    monitor_power off
    sleep 2
    monitor_power on
    sleep 5
  done
  ! monitor_lost
}

# GNOME uses a remembered permission up at each start and gives a new one. A start that
# hangs in between loses it, and then somebody has to approve the prompt again.
may_share() {
  local kept
  kept=$(busctl --user --timeout=10 call org.freedesktop.impl.portal.PermissionStore \
    /org/freedesktop/impl/portal/PermissionStore \
    org.freedesktop.impl.portal.PermissionStore List s remote-desktop) || return 0
  [[ "$kept" != "as 0" ]]
}

store() {
  gdbus call --session --timeout 10 --dest org.freedesktop.impl.portal.PermissionStore \
    --object-path /org/freedesktop/impl/portal/PermissionStore \
    --method "org.freedesktop.impl.portal.PermissionStore.$1" remote-desktop "${@:2}"
}

# The permission belongs to this token. The copy has it on the first line, and then
# what GNOME stored for it: ({'': ['yes']}, <data>)
token_file="${XDG_CONFIG_HOME:-$HOME/.config}/sunshine/portal_token"
permission_copy="${XDG_STATE_HOME:-$HOME/.local/state}/stream-display/permission"

remember_permission() {
  local token stored
  token=$(<"$token_file") || return 1
  stored=$(store Lookup "$token" 2>/dev/null) || return 1
  mkdir -p "$(dirname "$permission_copy")"
  (umask 077 && printf '%s\n%s\n' "$token" "$stored" >"$permission_copy.new")
  mv "$permission_copy.new" "$permission_copy"
}

put_permission_back() {
  local token stored apps
  [[ -r "$permission_copy" && -r "$token_file" ]] || return 0
  { read -r token && read -r stored; } <"$permission_copy"
  [[ "$token" == "$(<"$token_file")" ]] || return 0
  if store Lookup "$token" >/dev/null 2>&1; then return 0; fi
  stored=${stored#(}
  stored=${stored%)}
  apps=${stored%%, <*}
  store Set true "$token" "$apps" "${stored#"$apps", }" >/dev/null
  echo "GNOME had lost the permission to share the screen: put it back."
}

case "${1:-}" in
start)
  unlock_if_locked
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
  unlock
  ;;
unlock-if-locked)
  # Sunshine runs this before it captures the screen, which is before `start`.
  unlock_if_locked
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
  sleep 3
  find_monitor || true
  ;;
allow)
  put_permission_back
  ;;
guard)
  # systemd restarts Sunshine when it crashes, and not when it hangs while starting.
  silent=0
  restarts=0
  remembered=0
  while sleep 10; do
    if ((remembered == 0)) && sunshine_answers && remember_permission; then remembered=1; fi
    # It has crashed so often that systemd gave up. Stopped by hand it is not "failed".
    if systemctl --user --quiet is-failed sunshine.service && ((restarts < 3)); then
      sleep "$silent_limit"
      restarts=$((restarts + 1))
      echo "Sunshine has failed: starting it ($restarts of 3)."
      systemctl --user reset-failed sunshine.service || true
      systemctl --user start sunshine.service || true
      continue
    fi
    if systemctl --user --quiet is-failed sunshine.service; then continue; fi
    if ! systemctl --user --quiet is-active sunshine.service || sunshine_answers; then
      silent=0
      restarts=0
      continue
    fi
    silent=$((silent + 10))
    if ((silent < silent_limit)); then continue; fi
    silent=0
    # Its prompt needs a monitor to be seen on.
    if ! systemctl --user --quiet is-active "$unit"; then find_monitor || true; fi
    if ((restarts > 0)) && ! may_share; then
      # Another restart would take the prompt away from whoever is about to answer it.
      if ((restarts < 10)); then
        echo "Sunshine waits for its screen sharing prompt to be approved at the desk."
        restarts=10
      fi
    elif ((restarts < 3)); then
      restarts=$((restarts + 1))
      echo "Sunshine has not answered for $silent_limit s: restarting it ($restarts of 3)."
      # Or systemd refuses after five starts in a short time.
      systemctl --user reset-failed sunshine.service || true
      systemctl --user restart sunshine.service || true
    fi
  done
  ;;
*)
  echo "usage: stream-display start|stop|reset|unlock" >&2
  exit 2
  ;;
esac
