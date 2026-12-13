{ inputs }:
let
  username = "alexbn";
  hostName = "wiki-vm";

  # The media host's Syncthing copy of the vault (see profiles/media-server.nix).
  hostVault = "/home/${username}/projects/obsidian-vault";
  vault = "/home/${username}/Documents/obsidian-vault";

  mkMicrovmSystem = import ./lib/mk-microvm-system.nix { inherit inputs; };
in
mkMicrovmSystem {
  inherit hostName username;
  generateAgeKey = true;
  mem = 4096;
  vcpu = 4;
  homeVolumeSize = 16384;
  additionalUserProfiles = {
    alexbn.profiles = [ ];
  };
  extraShares = [
    {
      proto = "virtiofs";
      tag = "obsidian-vault";
      source = hostVault;
      mountPoint = vault;
    }
  ];
  extraModules = [
    (
      { config, pkgs, ... }:
      {
        # Reached only through Tailscale Serve; wiki-agents has no login, so it
        # listens on loopback and the tailnet ACLs are the access boundary.
        services.tailscale = {
          authKeyFile = config.sops.secrets."wiki-vm/tailscale-authkey".path;
          serve = {
            enable = true;
            services.wiki-agents.endpoints."tcp:443" = "http://127.0.0.1:${
              toString config.home-manager.users.${username}.services.wiki-agents.port
            }";
          };
        };

        sops.secrets."wiki-vm/tailscale-authkey" = { };

        home-manager.users.${username} = {
          services.wiki-agents = {
            enable = true;
            # Start at boot without anyone logging in.
            enableLinger = true;
          };
        };
      }
    )
  ];
}
