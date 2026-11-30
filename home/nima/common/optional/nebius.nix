{
  config,
  lib,
  pkgs,
  ...
}:

let
  # npc with the Testing Root CA added to its trust roots, so profiles pointing
  # at the testing stands (auth.beta.nebius.ai, *.tst.man.nbhost.net) work. Go
  # reads every cert in SSL_CERT_DIR on top of the system bundle, so prod
  # profiles are unaffected. Only npc gets the variable, plus anything npc
  # itself spawns, which inherits it; nothing else on the machine trusts the
  # testing CA.
  # --set-default leaves an SSL_CERT_DIR from the environment in charge: with
  # one already exported the testing CA is not added, and the testing profiles
  # fail with "x509: certificate signed by unknown authority". Only an env var
  # is set: unlike an added flag, that does not break completion (see the note
  # in pkgs/nebius-cli/generic.nix).
  npc = pkgs.symlinkJoin {
    inherit (pkgs.npc) pname version meta;
    paths = [ pkgs.npc ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/npc \
        --set-default SSL_CERT_DIR /etc/ssl/certs:${pkgs.nebius-test-certs}/etc/ssl/certs
    '';
  };
in
{
  options.my.nebius.npc.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = ''
      Install npc, the internal Nebius Private CLI.

      Its binary is fetched from artifactory.nebius.dev, and the testing root CA
      it is wrapped with from mirror.nebiusinfra.net; both are only reachable
      over Tailscale. Nix cannot degrade gracefully here, a failed fetch is a
      build failure that takes the whole activation down, and eval is pure so it
      cannot probe the network to decide. Set this to false to switch while off
      the corporate network.

      In practice the fetch only happens on the first build, after a version
      bump, or if the store path is garbage collected: an installed npc is a GC
      root via the home-manager generation, so routine switches never refetch.
    '';
  };

  # Nebius AI Cloud tooling. Both CLIs are built from ../../../pkgs/nebius-cli
  # and reach this module via the overlay in ../../../overlays.
  config.home.packages = [
    # Public, customer-facing CLI. User-level operations.
    pkgs.nebius-cli

    pkgs.awscli2
    pkgs.kubectl

    # The Nebius API is gRPC-first. Anything the CLI doesn't wrap is reachable
    # with: grpcurl -H "Authorization: Bearer $(nebius iam get-access-token)"
    pkgs.grpcurl
  ]
  ++ lib.optional config.my.nebius.npc.enable npc;
}
