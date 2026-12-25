# Home configuration for the personal devvm: GitHub over HTTPS with GH_TOKEN.
{
  imports = [ ./default.nix ];

  programs = {
    # Also registers gh as git's credential helper for github.com. Both read
    # GH_TOKEN from the environment, so no login is needed.
    gh.enable = true;

    # There is no SSH key in the VM; send SSH-style GitHub URLs over HTTPS.
    git.settings.url."https://github.com/".insteadOf = [
      "git@github.com:"
      "ssh://git@github.com/"
    ];
  };
}
