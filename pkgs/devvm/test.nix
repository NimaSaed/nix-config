# Runs ./test.sh against the packaged script. Part of `nix flake check`.
{
  callPackage,
  gitMinimal,
  jq,
  runCommand,
}:

runCommand "devvm-tests"
  {
    nativeBuildInputs = [
      gitMinimal
      jq
    ];
  }
  ''
    bash ${./test.sh} ${callPackage ./. { }}/bin/devvm
    touch $out
  ''
