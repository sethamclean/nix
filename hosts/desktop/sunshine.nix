{
  lib,
  pkgs,
  userName,
  ...
}:
# Sunshine streams the desktop to Moonlight on a virtual monitor with the client's
# resolution. `stream-display` keeps the real monitor off meanwhile. See the README.
let
  connector = "DP-1";

  # NVENC needs CUDA support, which nixpkgs leaves out by default.
  sunshine = (pkgs.sunshine.override { cudaSupport = true; }).overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./sunshine-portal-virtual-display.patch ];
  });

  # Root part, limited to one connector: `off` makes the kernel treat it as unplugged,
  # `detect` returns to normal detection. A reboot also resets it.
  monitorPower = pkgs.writeShellScript "stream-display-monitor-power" ''
    case "$1" in
      on) state=detect ;;
      off) state=off ;;
      *) exit 2 ;;
    esac
    for status in /sys/class/drm/card*-${connector}/status; do
      echo "$state" > "$status"
    done
  '';

  streamDisplay = pkgs.writeShellApplication {
    name = "stream-display";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
      pkgs.glib
      pkgs.systemd
    ];
    runtimeEnv.MONITOR_POWER = "${monitorPower}";
    text = builtins.readFile ./stream-display.sh;
  };
  helper = lib.getExe streamDisplay;
in
{
  services.sunshine = {
    enable = true;
    package = sunshine;
    openFirewall = true;
    settings = {
      capture = "portal";
      portal_virtual_display = "enabled";
      # The tray icon shares an event loop with the portal calls. When it cannot start,
      # launching a stream hangs.
      system_tray = "disabled";
      # The web UI (47990) answers only on this machine; use an SSH tunnel elsewhere.
      origin_web_ui_allowed = "pc";
    };
    applications.apps = [
      {
        name = "Desktop (virtual)";
        prep-cmd = [
          {
            do = "${helper} start";
            undo = "${helper} stop";
          }
        ];
        # Starts nothing on the desktop, so ending a stream closes no windows.
        cmd = "${helper} hold";
        auto-detach = "false";
      }
    ];
  };

  systemd.user.services.stream-display = {
    description = "Real monitor off while Moonlight streams";
    # Also stops, and so restores the monitor, when Sunshine crashes.
    bindsTo = [ "sunshine.service" ];
    after = [ "sunshine.service" ];
    serviceConfig = {
      ExecStartPre = "${helper} blank";
      ExecStart = "${pkgs.gnome-session}/bin/gnome-session-inhibit --inhibit idle:suspend --reason Streaming ${helper} watch";
      ExecStopPost = "${helper} restore";
    };
  };

  security.sudo.extraRules = [
    {
      users = [ userName ];
      commands =
        map
          (state: {
            command = "${monitorPower} ${state}";
            options = [ "NOPASSWD" ];
          })
          [
            "on"
            "off"
          ];
    }
  ];

  environment.systemPackages = [ streamDisplay ];
}
