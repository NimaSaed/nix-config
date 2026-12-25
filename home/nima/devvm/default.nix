# Shared home configuration for the ephemeral development VMs (hosts/devvm).
#
# Deliberately not imported: bitwarden.nix and bitwarden-ssh-agent.nix. An AI
# agent runs commands in these VMs, so the vault and SSH keys stay out.
{ lib, ... }:

{
  imports = [
    ../common/core
    ../common/optional/pi.nix
  ];

  home = {
    username = "nima";
    homeDirectory = "/home/nima";
    stateVersion = "26.05";
  };

  programs = {
    home-manager.enable = true;

    # The signing key lives in the Bitwarden agent, which the VM cannot reach.
    git.signing.signByDefault = lib.mkForce false;

    # Load the credentials written to tmpfs after boot (see hosts/devvm).
    bash.bashrcExtra = lib.mkAfter ''
      if [ -r /run/devvm/env ]; then
        . /run/devvm/env
      fi
    '';

    # No Wayland here, so wl-copy (common/core/tmux.nix) cannot work. Copy to
    # the tmux buffer; set-clipboard forwards it to the local terminal (OSC 52).
    tmux.extraConfig = lib.mkAfter ''
      bind-key -T copy-mode-vi 'y' send -X copy-selection-and-cancel
    '';
  };
}
