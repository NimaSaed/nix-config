# Everything specific to running a devvm on Proxmox: disk image, virtual
# hardware, and first-boot configuration.
{ lib, modulesPath, ... }:

{
  imports = [
    # Defines the disk layout (ESP + ext4 root that grows to the clone's disk
    # size), systemd-boot, and system.build.image (qcow2).
    #
    # Imported directly instead of going through system.build.images.qemu-efi,
    # so the configuration has file systems and evaluates on its own too.
    (modulesPath + "/virtualisation/disk-image.nix")
    (modulesPath + "/profiles/qemu-guest.nix")
  ];

  # Lets Proxmox report the VM's IP address and shut it down cleanly.
  services.qemuGuest.enable = true;

  # Serial console, for `qm terminal` and the xterm.js console.
  boot.kernelParams = [
    "console=tty0"
    "console=ttyS0"
  ];

  # Proxmox passes the VM name through a cloud-init drive. Only the hostname comes
  # from there; the network, users and keys are in Nix.
  services.cloud-init = {
    enable = true;
    settings = {
      network.config = "disabled";
      # Skip probing for cloud providers' metadata services.
      datasource_list = [
        "NoCloud"
        "ConfigDrive"
      ];
      # The default modules also manage users and regenerate the SSH host keys
      # after sshd has started.
      cloud_init_modules = [
        "seed_random"
        "update_hostname"
      ];
      cloud_config_modules = [ ];
      cloud_final_modules = [ ];
    };
  };
  networking = {
    hostName = lib.mkForce ""; # set by cloud-init
    useDHCP = false; # configured below

    # `devvm up` blocks the home network, including its DNS server.
    nameservers = [
      "1.1.1.1"
      "8.8.8.8"
    ];
  };

  # Take only an address and a route from the home network.
  systemd.network = {
    enable = true;
    networks."10-lan" = {
      matchConfig = {
        Type = "ether";
        Kind = "!*"; # not the virtual interfaces of containers
      };
      networkConfig = {
        DHCP = "ipv4";
        IPv6AcceptRA = false; # the firewall blocks IPv6
      };
      dhcpV4Config = {
        UseDNS = false;
        UseNTP = false;
      };
    };
  };
}
