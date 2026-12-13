{ inputs }:
let
  username = "netclaw";
  hostName = "agent-vm";

  mkMicrovmSystem = import ./lib/mk-microvm-system.nix { inherit inputs; };
in
mkMicrovmSystem {
  inherit hostName username;
  generateAgeKey = true;
  homeVolumeSize = 16384;
  extraShares = [
    {
      proto = "virtiofs";
      tag = "agent-vm-projects";
      source = "/home/alexbn/projects";
      mountPoint = "/home/${username}/.netclaw/workspaces";
    }
  ];
  extraModules = [
    (
      {
        config,
        lib,
        pkgs,
        ...
      }:
      {
        environment.systemPackages = [
          inputs.netclaw.packages.${pkgs.stdenv.hostPlatform.system}.netclaw
          pkgs.gws
        ];

        # netclawd's shell_execute hardcodes /bin/bash, which doesn't exist on
        # NixOS (non-FHS — NixOS only symlinks /bin/sh by default). Mirror that
        # same mechanism for /bin/bash until netclaw resolves the shell via
        # $PATH/$SHELL instead.
        system.activationScripts.netclawBinBash = ''
          mkdir -m 0755 -p /bin
          ln -sf ${pkgs.bash}/bin/bash /bin/.bash.tmp
          mv /bin/.bash.tmp /bin/bash
        '';

        home-manager.users.${username} =
          { lib, osConfig, ... }:
          {
            shell.enable = true;

            neovim.enable = true;

            systemd.user.services.netclawd = {
              Unit = {
                Description = "netclaw daemon";
                After = [ "network.target" ];
              };
              Service = {
                ExecStart = "${inputs.netclaw.packages.${pkgs.stdenv.hostPlatform.system}.netclaw}/bin/netclawd";
                Restart = "on-failure";
                RestartSec = 5;
                EnvironmentFile = osConfig.sops.templates.netclaw-env.path;
              };
              Install.WantedBy = [ "default.target" ];
            };

            home.activation.seedNetclawConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              if [ ! -e "$HOME/.netclaw/config/netclaw.json" ]; then
                mkdir -p "$HOME/.netclaw/config"
                echo '{"configVersion":1}' > "$HOME/.netclaw/config/netclaw.json"
              fi
            '';
          };

        services.tailscale = {
          authKeyFile = config.sops.secrets."netclaw/tailscale-authkey".path;
          serve = {
            enable = true;
            services.netclawd.endpoints."tcp:443" = "http://127.0.0.1:5199";
          };
        };

        # Backup .netclaw agent data (schedules, jobs, skills, identity) to
        # Backblaze B2, excluding anything secret-shaped that lives alongside it.
        backup = {
          enable = true;
          paths = [ "/home/${username}/.netclaw" ];
          excludePatterns = [
            "**/.netclaw/config/secrets.json"
            "**/.netclaw/keys/**"
            "**/.netclaw/workspaces/**"
            "**/.git"
            "**/cache/**"
            "**/tmp/**"
            "**/.cache/**"
            "**/node_modules/**"
            "**/target/**"
          ];
        };

        sops = {
          secrets."netclaw/openai-api-key" = { };
          secrets."netclaw/tailscale-authkey" = { };
          secrets."netclaw/discord-bot-token" = { };
          secrets."netclaw/gws-service-account-key" = {
            owner = username;
          };
          secrets."netclaw/gws-user-oauth-creds" = {
            owner = username;
          };
          templates."netclaw-env" = {
            owner = username;
            content = ''
              NETCLAW_Providers__openai__Type=openai
              NETCLAW_Providers__openai__ApiKey=${config.sops.placeholder."netclaw/openai-api-key"}
              NETCLAW_Discord__BotToken=${config.sops.placeholder."netclaw/discord-bot-token"}
              NETCLAW_Discord__Enabled=true
              GOOGLE_WORKSPACE_CLI_CREDENTIALS_FILE=${config.sops.secrets."netclaw/gws-service-account-key".path}
              GWS_DRIVE_USER_CREDS_FILE=${config.sops.secrets."netclaw/gws-user-oauth-creds".path}
            '';
          };
        };
      }
    )
  ];
}
