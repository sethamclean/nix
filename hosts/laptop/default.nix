{ pkgs, ... }:
# Ubuntu laptop. Home-manager manages only the OpenShell gateway (microVM driver) as a
# user service; the tools come from the `laptop` profile. Apply with:
#   nix run home-manager -- switch --flake .#laptop
# The gateway and driver come from nix/pkgs/openshell-gateway.nix. Ubuntu has glibc, so
# the upstream binaries need no nix-ld.
let
  userName = "seth";

  # Ultrawide zones for Ubuntu's Tiling Assistant: 25% | 50% | 25%. Activating the layout
  # steps through each zone and offers a window for it. Fractions are of the screen.
  zone = x: width: {
    rect = {
      inherit x width;
      y = 0;
      height = 1;
    };
    appId = null;
    loopType = null;
  };
  tilingLayouts = [
    {
      _name = "Ultrawide 25-50-25";
      _items = [
        (zone 0 0.25)
        (zone 0.25 0.5)
        (zone 0.75 0.25)
      ];
    }
  ];
  dataDir = "/home/${userName}/.local/share/openshell-gateway";

  # Smaller than the desktop: this machine is also the daily driver (16 threads, 32 GB).
  # Guest memory is allocated on demand, but the guest keeps its page cache.
  gatewayConfig = (pkgs.formats.toml { }).generate "openshell-gateway.toml" {
    openshell = {
      version = 2;
      gateway.compute_driver = "vm";
      drivers.vm = {
        vcpus = 8;
        mem_mib = 12288;
        overlay_disk_mib = 32768;
      };
    };
  };

  generateCerts = pkgs.writeShellScript "openshell-generate-certs" ''
    set -eu
    mkdir -p ${dataDir}
    if [ ! -f ${dataDir}/tls/ca.crt ]; then
      ${pkgs.openshell-gateway}/bin/openshell-gateway generate-certs --output-dir ${dataDir}/tls
    fi
  '';
in
{
  imports = [ ./llama-cpp.nix ];

  home = {
    username = userName;
    homeDirectory = "/home/${userName}";
    stateVersion = "25.05";
    # The CLI reads the mTLS bundle from here (login shells only).
    sessionVariables.OPENSHELL_LOCAL_TLS_DIR = "${dataDir}/tls";
  };

  # The extension reads its layouts from this file. It is read-only here, so edit the
  # layouts in this repo, not in the extension's preferences.
  xdg.configFile."tiling-assistant/layouts.json".text = builtins.toJSON tilingLayouts;

  dconf.settings."org/gnome/shell/extensions/tiling-assistant".activate-layout0 = [
    "<Super><Alt>l"
  ];

  # Nerd Font (patched Source Code Pro) for terminals and Neovim, as on the desktop.
  # Ghostty asks for "SauceCodePro Nerd Font Mono". fontconfig does not scan the Nix
  # profile on Ubuntu, so home-manager registers the font directory.
  home.packages = [ pkgs.nerd-fonts.sauce-code-pro ];
  fonts.fontconfig.enable = true;

  # Apps pinned to the dock.
  dconf.settings."org/gnome/shell".favorite-apps = [
    "google-chrome.desktop"
    "com.mitchellh.ghostty.desktop"
    "slack.desktop"
  ];

  # Dock: no Trash icon. It hides when a window overlaps it (not fixed to the screen edge).
  dconf.settings."org/gnome/shell/extensions/dash-to-dock" = {
    show-trash = false;
    dock-fixed = false;
    autohide = true;
    intellihide = true;
  };

  # Touchpad: a two-finger press is a right click, three fingers a middle click.
  dconf.settings."org/gnome/desktop/peripherals/touchpad".click-method = "fingers";

  # Caps Lock acts as Ctrl.
  dconf.settings."org/gnome/desktop/input-sources".xkb-options = [ "ctrl:nocaps" ];

  # Home-manager's own profile must not ship files the `laptop` profile already has
  # (it conflicts on man-db's `accessdb.8.gz`).
  programs.man.enable = false;

  systemd.user.services.openshell-gateway = {
    Unit.Description = "OpenShell gateway (microVM driver)";
    Install.WantedBy = [ "default.target" ];
    Service = {
      # `openshell-driver-vm` is looked up on PATH; the driver runs `mke2fs` from the host.
      Environment = [
        "PATH=${pkgs.openshell-gateway}/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
        "OPENSHELL_GATEWAY_CONFIG=${gatewayConfig}"
        "OPENSHELL_LOCAL_TLS_DIR=${dataDir}/tls"
        "OPENSHELL_SERVER_PORT=8080"
        "OPENSHELL_DB_URL=sqlite:${dataDir}/gateway-vm.db"
      ];
      Restart = "on-failure";
      RestartSec = "10s";
      ExecStartPre = "${generateCerts}";
      ExecStart = "${pkgs.openshell-gateway}/bin/openshell-gateway";
    };
  };
}
