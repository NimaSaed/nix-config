{
  # Hardened sshd: public keys only. Import this instead of setting
  # services.openssh.enable per host, so no host can miss the hardening.
  # Ciphers, KEX and MACs are left alone: the NixOS defaults are already strict
  # and keep up with new releases, a pinned list would not.
  services.openssh = {
    enable = true;

    # Only accept keys declared in this repo (/etc/ssh/authorized_keys.d), so
    # nothing can persist access by appending to ~/.ssh/authorized_keys.
    authorizedKeysInHomedir = false;

    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      # Allowlist: any method not named here is refused, even if enabled later.
      AuthenticationMethods = "publickey";
      # Colmena and remote builds log in as root, with a key.
      PermitRootLogin = "prohibit-password";
      AllowUsers = [
        "root"
        "nima"
      ];
    };
  };
}
