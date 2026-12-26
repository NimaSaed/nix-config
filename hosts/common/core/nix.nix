# Nix settings, garbage collection and rollback policy for every host.
#
# Imported by both NixOS and nix-darwin. Hosts can override any mkDefault.
# Peanut (Ubuntu) can't import this; keep nix.gc in home/nima/peanut.nix in sync.
{ lib, options, ... }:

{
  config = lib.mkMerge [
    {
      nix = {
        settings = {
          experimental-features = [
            "nix-command"
            "flakes"
          ];

          # Safety net for builds on the host itself: when free space drops
          # below min-free, delete unreferenced paths until max-free is
          # available. Never deletes generations.
          min-free = lib.mkDefault (1 * 1024 * 1024 * 1024);
          max-free = lib.mkDefault (5 * 1024 * 1024 * 1024);
        };

        # Everything comes from the flake. <nixpkgs> resolves to its nixpkgs.
        channel.enable = false;

        # Delete generations older than 14 days, then everything unreferenced.
        # The generation that was active 14 days ago is kept, so a host that is
        # rarely deployed can still roll back its latest deploy.
        gc = {
          automatic = lib.mkDefault true;
          options = lib.mkDefault "--delete-older-than 14d";
        };

        # Hard-link identical files in a weekly pass. Not
        # settings.auto-optimise-store, which does it during every build and can
        # slow builds down.
        optimise.automatic = lib.mkDefault true;
      };
    }

    # NixOS only: nix-darwin has no boot loader, and its gc and optimise already
    # default to Sunday 03:15 and 04:15. Tests `options` because using `pkgs`
    # here would be infinite recursion.
    (lib.optionalAttrs (options ? boot) {
      nix.gc.dates = lib.mkDefault "Sun 03:15";
      nix.optimise.dates = lib.mkDefault "Sun 04:15";

      # Boot menu entries. Bounds how full the ESP gets; older generations stay
      # available until gc removes them.
      boot.loader.systemd-boot.configurationLimit = lib.mkDefault 5;
      boot.loader.grub.configurationLimit = lib.mkDefault 5;
    })
  ];
}
