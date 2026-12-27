# What keeps the desktop and a Moonlight stream alive when something takes all the memory.
#
# There was no swap at all, so a full memory left the kernel nothing to give up but the code of running programs, which it
# then read from the disk again and again: the machine froze and the stream dropped.
{ lib, ... }:
let
  # Memory the kernel takes from everything else first. A child is only kept as much as all of its parents are, so each
  # level up to the slice of all users has to name what those below it need.
  keep = amount: {
    MemoryLow = amount;
  };
  dropin = amount: {
    overrideStrategy = "asDropin";
    sliceConfig = keep amount;
  };
in
{
  # Swap in memory, compressed: a short spike slows things down instead of freezing them. No disk is used.
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
  };
  boot.kernel.sysctl = {
    # Swap this fast is better used early than the page cache dropped, and gains nothing from reading ahead.
    "vm.swappiness" = 180;
    "vm.page-cluster" = 0;
  };

  systemd.slices."user" = dropin "5G";
  systemd.slices."user-1000" = dropin "5G";
  systemd.services."user@1000" = {
    overrideStrategy = "asDropin";
    # It is the whole session: a restart would log out. The limits apply without one.
    restartIfChanged = false;
    # NixOS adds its own PATH and more, which the whole session would get.
    environment = lib.mkForce { };
    serviceConfig = keep "5G";
  };
  # GNOME Shell and what belongs to it.
  systemd.user.slices."session" = dropin "3G";
  systemd.user.slices."app" = dropin "2G";

  systemd.user.services.sunshine.serviceConfig = keep "1G" // {
    CPUWeight = 1000;
    IOWeight = 1000;
  };
}
