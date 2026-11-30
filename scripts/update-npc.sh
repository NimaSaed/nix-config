#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

die() { echo "$*" >&2; exit 1; }

# Everything is looked up and verified first; the two files are only rewritten
# at the very end. A failure anywhere therefore leaves both untouched, instead
# of npc bumped and the certificate not.

npc_file=pkgs/nebius-cli/npc.nix
certs_file=pkgs/nebius-cli/test-certs.nix

# The key apt already trusts for mirror.nebiusinfra.net.
keyring=/etc/apt/keyrings/nebius-crypto.gpg

for tool in curl nix gpgv dpkg-deb openssl; do
  command -v "$tool" >/dev/null || die "missing $tool"
done
[[ -r $keyring ]] || die "missing $keyring"

# --- npc -------------------------------------------------------------------

base=https://artifactory.nebius.dev/artifactory/npc

npc_version=$(curl -fsS --max-time 10 "$base/release/stable")
[[ $npc_version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "unexpected version: $npc_version"

sha256=$(curl -fsS --max-time 10 "$base/release/$npc_version/linux/x86_64/npc.sha256")
npc_hash=$(nix hash convert --hash-algo sha256 --to sri "$sha256")

# --- Testing Root CA (nebius-test-certs apt package) -----------------------
#
# This pins a trust anchor, so the mirror's index is not taken on faith: the
# signed InRelease is checked against the key apt already trusts for this
# mirror, and the package index against the hash InRelease lists for it.

mirror=https://mirror.nebiusinfra.net/nebius/crypto
index=security/binary-amd64/Packages

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# gpgv reports on stderr even when the signature is good, so its output is
# kept back and only shown when the check fails.
curl -fsS --max-time 10 -o "$tmp/InRelease" "$mirror/dists/testing/InRelease"
gpgv_output=$(gpgv -q --keyring "$keyring" --output "$tmp/Release" "$tmp/InRelease" 2>&1) \
  || die "InRelease signature check failed:"$'\n'"$gpgv_output"

curl -fsS --max-time 10 -o "$tmp/Packages" "$mirror/dists/testing/$index"
grep -qE "^ $(sha256sum "$tmp/Packages" | cut -d' ' -f1) +[0-9]+ $index\$" "$tmp/Release" \
  || die "Packages does not match the signed InRelease"

# Latest version: "<version> <filename> <sha256>".
read -r certs_version filename sha256 < <(
  awk -v RS= '/(^|\n)Package: nebius-test-certs(\n|$)/ {
    for (i = split($0, line, "\n"); i > 0; i--) { split(line[i], kv, ": "); f[kv[1]] = kv[2] }
    print f["Version"], f["Filename"], f["SHA256"]
  }' "$tmp/Packages" | sort -V | tail -n 1
) || die "nebius-test-certs not found in the package index"
[[ $certs_version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "unexpected version: $certs_version"
[[ $filename == "pool/n/nebius-test-certs_${certs_version}_all.deb" ]] || die "unexpected filename: $filename"

curl -fsS --max-time 10 -o "$tmp/certs.deb" "$mirror/$filename"
echo "$sha256  $tmp/certs.deb" | sha256sum -c --quiet
certs_hash=$(nix hash convert --hash-algo sha256 --to sri "$sha256")

# Which root is being pinned, against the one recorded at the last bump.
dpkg-deb -x "$tmp/certs.deb" "$tmp/certs"
cert=$tmp/certs/usr/local/share/ca-certificates/TestingRootCA.crt
fingerprint=$(openssl x509 -in "$cert" -noout -fingerprint -sha256 | cut -d= -f2)
[[ $fingerprint =~ ^([0-9A-F]{2}:){31}[0-9A-F]{2}$ ]] || die "unexpected fingerprint: $fingerprint"
details=$(openssl x509 -in "$cert" -noout -subject -enddate | paste -sd' ')

old_fingerprint=$(sed -n -E 's|.*fingerprint = "(.*)";.*|\1|p' "$certs_file")
[[ -n $old_fingerprint ]] || die "no recorded fingerprint in $certs_file"

# --- Write -----------------------------------------------------------------

sed -i -E "s|version = \".*\"|version = \"$npc_version\"|; s|hash = \".*\"|hash = \"$npc_hash\"|" "$npc_file"
sed -i -E "s|version = \".*\"|version = \"$certs_version\"|; s|hash = \".*\"|hash = \"$certs_hash\"|; s|fingerprint = \".*\"|fingerprint = \"$fingerprint\"|" "$certs_file"

echo "npc pinned to $npc_version"
echo "nebius-test-certs pinned to $certs_version"
echo "  $details"
echo "  sha256 $fingerprint"

# A rotated root is announced last and straight on the terminal, so it is seen
# even with the script's output piped or redirected. Without a terminal it
# goes to stderr.
if [[ $fingerprint != "$old_fingerprint" ]]; then
  if { exec 3>/dev/tty; } 2>/dev/null; then
    red=$'\e[1;31m' reset=$'\e[0m'
  else
    exec 3>&2
    red='' reset=''
  fi
  cat >&3 <<EOF

${red}==================== TESTING ROOT CA CHANGED ====================${reset}
${red}  was: $old_fingerprint${reset}
${red}  now: $fingerprint${reset}
${red}       $details${reset}
${red}=================================================================${reset}
npc trusts the new root from the next home-manager switch. Confirm the
rotation is expected before committing $certs_file.

EOF
fi
