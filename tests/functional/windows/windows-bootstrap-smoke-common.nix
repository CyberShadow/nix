let
  windowsCmdBase = {
    system = builtins.currentSystem;
    SystemRoot = "C:\\Windows";
    windir = "C:\\Windows";
    ComSpec = "C:\\Windows\\System32\\cmd.exe";
    PATH = "C:\\Windows\\System32;C:\\Windows";
    builder = "C:\\Windows\\System32\\cmd.exe";
  };
in
{
  fetchFlat =
    {
      name,
      url,
      sha256,
    }:
    builtins.derivation (
      windowsCmdBase
      // {
        inherit name;
        __noChroot = true;
        args = [
          "/D"
          "/Q"
          "/C"
          "C:\\Windows\\System32\\curl.exe -fL ${url} -o %out%"
        ];
        outputHashAlgo = "sha256";
        outputHashMode = "flat";
        outputHash = sha256;
      }
    );

  mkWindowsCmdDerivation =
    {
      name,
      attrs ? { },
      passAsFile ? [ ],
      command,
    }:
    builtins.derivation (
      windowsCmdBase
      // attrs
      // {
        inherit name passAsFile;
        PATHEXT = ".COM;.EXE;.BAT;.CMD";
        args = [
          "/D"
          "/Q"
          "/C"
          command
        ];
      }
    );
}
