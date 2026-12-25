# The `devvm` command (pkgs/devvm), for machines that launch development VMs.
# Needs bitwarden.nix for `bw`.
{ config, pkgs, ... }:

{
  home.packages = [ pkgs.devvm ];

  # Each running VM is reachable as <name>.devvm.
  programs.ssh.includes = [ "${config.xdg.stateHome}/devvm/*/ssh_config" ];
}
