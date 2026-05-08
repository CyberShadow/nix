let
  comspec = builtins.getEnv "COMSPEC";
  suffix = builtins.getEnv "NIX_WINDOWS_FLAT_FOD_SUFFIX";
in

derivation {
  name = "windows-flat-fod-registration" + (if suffix == "" then "" else "-${suffix}");
  system = builtins.currentSystem;

  builder = if comspec != "" then comspec else "C:/Windows/System32/cmd.exe";
  args = [
    "/D"
    "/Q"
    "/C"
    "echo hi>%out%"
  ];

  outputHashMode = "flat";
  outputHashAlgo = "sha256";
  outputHash = "44723dd4d0e0d46a3c7fa8aca254b61c27b6b5789f96177e82c80700409f1535";
}
