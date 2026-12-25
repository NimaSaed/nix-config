# Shared base for the ephemeral development VMs.
#
# These VMs are cloned from a prebuilt image and destroyed after use, never
# updated in place: change this config, rebuild the image, clone again.
#
# Nothing here may depend on the platform or the disk layout. That lives in
# ./proxmox.nix, so another target (e.g. a cloud VM with an encrypted disko
# layout) can replace that one file and reuse the rest.
{ lib, pkgs, ... }:

{
  imports = [
    ../common/core
    ../common/optional/openssh.nix
    ../common/users/nima
  ];

  time.timeZone = "Europe/Amsterdam";

  # Compressed RAM swap: the image has no swap partition.
  zramSwap.enable = true;

  # A separate password, so the image does not contain the one my other hosts use.
  # Only for the Proxmox console: SSH accepts keys only.
  users.users.nima.initialHashedPassword = lib.mkForce "$y$j9T$wZJpAHlzTCWRTSD0AXdgB.$i0zn.Yn9RmloF6hPMcmDc3/q9piWk05tdWAFLYf9YOA";

  # The VM itself is the security boundary, and it is disposable.
  security.sudo.wheelNeedsPassword = false;

  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
  };

  # `devvm down` copies the pi sessions out with rsync.
  environment.systemPackages = [ pkgs.rsync ];

  # Credentials are written here over SSH after boot (/run is a tmpfs, so they
  # never reach the disk) and sourced by the shell, see home/nima/devvm.
  # Never put secrets in this config: the image is a world-readable store path.
  systemd.tmpfiles.rules = [ "d /run/devvm 0700 nima users -" ];

  system.stateVersion = "26.05";
}
