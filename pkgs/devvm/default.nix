# Command for creating and destroying ephemeral development VMs on Proxmox.
# The images it deploys are defined in hosts/devvm.
#
# `bw`, `nix` and `ssh` come from the user's environment: bw is installed by
# Homebrew on macOS, and ssh must match the user's own SSH config and agent.
{
  lib,
  writeShellApplication,
  cacert,
  coreutils,
  curl,
  jq,
  rsync,
  # Not secret. Each can also be overridden through its environment variable.
  settings ? {
    DEVVM_FLAKE = "github:nimasaed/nix-config"; # images are built from here
    DEVVM_PVE_URL = "https://pve.nmsd.xyz:8006"; # name must be in the certificate
    DEVVM_PVE_NODE = "pve";
    DEVVM_PVE_POOL = "devvm";
    DEVVM_PVE_STORAGE = "local-zfs"; # VM disks
    DEVVM_PVE_IMAGE_STORAGE = "local"; # uploads; needs the "import" content type
    DEVVM_PVE_BRIDGE = "vmbr0";
    # Proxmox has an ACME certificate, so the public CAs are enough.
    DEVVM_PVE_CA = "${cacert}/etc/ssl/certs/ca-bundle.crt";
    DEVVM_CORES = "4";
    DEVVM_MEMORY = "8192"; # MiB
    DEVVM_DISK = "40"; # GiB
  },
}:

writeShellApplication {
  name = "devvm";
  runtimeInputs = [
    coreutils # timeout, missing on macOS
    curl
    jq
    rsync
  ];
  text =
    lib.concatStrings (
      lib.mapAttrsToList (name: value: ''
        : "''${${name}:=${value}}"
      '') settings
    )
    + builtins.readFile ./devvm.sh;
  meta.description = "Ephemeral development VMs on Proxmox";
}
