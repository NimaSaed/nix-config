# Runs ./test.sh against the packaged script. Part of `nix flake check`.
{
  callPackage,
  gitMinimal,
  jq,
  rsync,
  runCommand,
}:

runCommand "devvm-tests"
  {
    nativeBuildInputs = [
      gitMinimal
      jq
      rsync
    ];
  }
  ''
    bash ${./test.sh} ${callPackage ./. { }}/bin/devvm
    touch $out
  ''
