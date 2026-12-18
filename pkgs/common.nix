{
  final,
  prev,
  inputs,
  versions,
}:
let
  sys = prev.stdenv.hostPlatform.system;
in
{
  firn = inputs.firn.packages.${sys}.firn;
}
