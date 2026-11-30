# Testing Root CA for the Nebius testing stands (beta / man-testing). It signs
# auth.beta.nebius.ai and *.private-api.tst.man.nbhost.net, which the prod roots
# Ubuntu's nebius-certs apt package installs do not cover.
#
# Taken from the official nebius-test-certs apt package on the internal mirror
# rather than vendored, so this repo holds only a version, a hash and the
# root's fingerprint. The output is a directory suitable for SSL_CERT_DIR: it
# is added to npc alone (see home/nima/common/optional/nebius.nix) instead of
# to the system trust store, so the rest of the machine does not trust a
# testing CA.
#
# The package also ships the Gamma and testing Dev-Tools roots; they are left
# out until something needs them.
#
# Bump with scripts/update-npc.sh. Like npc, the mirror is only reachable on
# the corporate network.
{
  lib,
  stdenvNoCC,
  fetchurl,
  dpkg,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "nebius-test-certs";
  version = "1.0.9";

  src = fetchurl {
    url = "https://mirror.nebiusinfra.net/nebius/crypto/pool/n/nebius-test-certs_${finalAttrs.version}_all.deb";
    hash = "sha256-eLJ6si90HIjOGxEeyPWSqHUkPmNrCKRhbV3cqrD6hJI=";
  };

  # dpkg's setup hook unpacks the .deb into ./root, which then becomes the
  # source root, so no unpackPhase is needed.
  nativeBuildInputs = [ dpkg ];

  installPhase = ''
    runHook preInstall
    install -Dm444 usr/local/share/ca-certificates/TestingRootCA.crt \
      $out/etc/ssl/certs/TestingRootCA.crt
    runHook postInstall
  '';

  # SHA-256 of TestingRootCA.crt, recorded by scripts/update-npc.sh. The build
  # does not read it: the script compares it with the root in a new package and
  # warns on the terminal when the CA has been rotated, and the change then
  # also shows up in the diff of this file.
  passthru.fingerprint = "5C:E9:2C:B0:13:42:84:EC:C8:28:DE:BD:59:9D:5C:12:86:74:7C:08:89:24:ED:19:E2:82:4C:6D:61:E8:34:33";

  meta = {
    description = "Nebius Testing Root CA, for the internal testing stands";
    # The apt package declares no license.
    license = lib.licenses.unfree;
    platforms = lib.platforms.all;
  };
})
