{ inputs }:
let
  username = "alexbn";
  hostName = "dev-vm";

  mkMicrovmSystem = import ./lib/mk-microvm-system.nix { inherit inputs; };
in
mkMicrovmSystem {
  inherit hostName username;
  mem = 16384;
  vcpu = 8;
  # Writable store layer for things built inside the VM (sparse image).
  rwStoreSize = 81920;
  additionalUserProfiles = {
    alexbn.profiles = [ ];
  };
  extraShares = [
    {
      proto = "virtiofs";
      tag = "workspaces";
      source = "/home/${username}/workspaces";
      mountPoint = "/home/${username}/workspaces";
    }
    {
      proto = "virtiofs";
      tag = "documents";
      source = "/home/${username}/Documents";
      mountPoint = "/home/${username}/Documents";
    }
  ];
  extraModules = [
    (
      { pkgs, ... }:
      {
        # Reclaim host RAM after memory-heavy runs (e.g. large vitest suites)
        # instead of it staying pinned to the VM's RSS for its whole lifetime.
        microvm.balloon = true;

        services.vscode-server.enable = true;

        networking.firewall.allowedTCPPorts = [
          # node/vite/react/webpack dev servers
          3000
          4200
          5173
          8080
          4000
          5000
          5001
          8000
          8081
          6006
          35729
          3773
          # wiki-agents
          4320
        ];

        services.rag-ai.backing = {
          enable = true;
          user = username;
        };

        home-manager.users.${username} = {
          home.packages = [ pkgs.mkcert ];

          services.rag-ai = {
            enable = true;
            docsDir = "/home/${username}/Documents/obsidian-vault";
            port = 8010; # 8000 is left for dev servers
          };

          services.wiki-agents = {
            enable = true;
            browser.enable = true;
          };
        };
      }
    )
  ];
}
