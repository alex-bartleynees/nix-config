{ inputs }:
let
  inherit (inputs.nixpkgs) lib;

  gitConfig = {
    userName = "Alex Bartley Nees";
    userEmail = "alexbartleynees@gmail.com";
    workEmail = "alexander.nees@valocityglobal.com";
  };
in
{
  "alexbn@linux" = {
    username = "alexbn";
    userProfiles = [ "developer" ];
    inherit gitConfig;
  };

  "exedev@linux" = {
    username = "exedev";
    homeDirectory = "/home/exedev";
    userProfiles = [
      "developer"
      "agent-tools"
      "work"
    ];
    themeName = "gruvbox";
    inherit gitConfig;
    extraModules = [
      {
        claude-code.enableSandbox = lib.mkForce false;
        opencode.enableSandbox = lib.mkForce false;
        codex.enableSandbox = lib.mkForce false;

        rex = {
          enable = true;
          enableLinger = true;
          tailnetListener.enable = true;
        };

        services.wiki-agents = {
          enable = true;
          browser.enable = true;
          enableLinger = true;
        };
      }
    ];
  };
}
