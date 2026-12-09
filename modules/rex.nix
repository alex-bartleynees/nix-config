{
  nixosConfig =
    {
      config,
      inputs,
      lib,
      pkgs,
      users,
      ...
    }:
    let
      cfg = config.rex;
      primaryUser = builtins.head cfg.users;
    in
    {
      imports = [ inputs.rex.nixosModules.default ];

      options.rex = {
        enable = lib.mkEnableOption "Rex server";
        users = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ (builtins.head users).username ];
        };
        principals = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [
            "tailscale:tag:full-access"
            "tailscale:tag:rex-access"
          ];
        };
        tailscaleServe = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
          };
          httpsPort = lib.mkOption {
            type = lib.types.port;
            default = 7297;
          };
        };
        tailnetListener = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
          };
          port = lib.mkOption {
            type = lib.types.port;
            default = 7297;
          };
        };
      };

      config = lib.mkIf cfg.enable {
        users.users = lib.genAttrs cfg.users (_: {
          linger = true;
        });

        services.rex.loginServer = {
          enable = true;
          tailscaleServe = {
            enable = cfg.tailscaleServe.enable;
            httpsPort = cfg.tailscaleServe.httpsPort;
          };
          extraListen = lib.optional cfg.tailnetListener.enable "tailnet://:${toString cfg.tailnetListener.port}";
          accounts = lib.genAttrs cfg.users (_: {
            inherit (cfg) principals;
          });
          defaults = lib.genAttrs cfg.principals (_: primaryUser);
        };

        networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts =
          lib.optional cfg.tailnetListener.enable cfg.tailnetListener.port;

        # tailscaled reports ready before tailscale0 has an assigned tailnet IP,
        # so wait briefly for a tailnet address before starting rex-login-server.
        systemd.services.rex-login-server = lib.mkIf cfg.tailnetListener.enable {
          serviceConfig.ExecStartPre = pkgs.writeShellScript "rex-wait-for-tailnet" ''
            for _ in $(seq 1 60); do
              if ${pkgs.tailscale}/bin/tailscale ip -4 >/dev/null 2>&1; then
                exit 0
              fi
              sleep 0.5
            done
          '';
        };
      };
    };

  homeConfig =
    {
      config,
      inputs,
      lib,
      pkgs,
      username,
      osConfig ? { },
      userProfiles ? [ ],
      ...
    }:
    let
      cfg = config.rex;
      osRex = osConfig.rex or { };
      osRexEnabled = (osRex.enable or false) && builtins.elem username (osRex.users or [ username ]);
    in
    {
      imports = [ inputs.rex.homeManagerModules.default ];

      options.rex = {
        enable = lib.mkEnableOption "Rex personal server";
        enableLinger = lib.mkOption {
          type = lib.types.bool;
          default = false;
        };
        tailscale = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = !osRexEnabled && !cfg.tailnetListener.enable;
          };
          hostname = lib.mkOption {
            type = lib.types.str;
            default = "rex";
          };
          allowTailnetMembers = lib.mkOption {
            type = lib.types.bool;
            default = false;
          };
        };
        tailnetListener = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
          };
          port = lib.mkOption {
            type = lib.types.port;
            default = 7297;
          };
          allowIdentified = lib.mkOption {
            type = lib.types.bool;
            default = true;
          };
        };
      };

      config = lib.mkMerge [
        (lib.mkIf (osRexEnabled || builtins.elem "rex" userProfiles) {
          rex.enable = lib.mkDefault true;
        })
        (lib.mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
          programs.rex.sshGuard = lib.mkDefault config.programs.ssh.enable;
          programs.rex.config = lib.mkDefault ./rex-init.lua;

          services.rex = {
            enable = true;
            extraListen = lib.optional cfg.tailnetListener.enable "tailnet://:${toString cfg.tailnetListener.port}";
            extraArgs = lib.optional (
              cfg.tailnetListener.enable && cfg.tailnetListener.allowIdentified
            ) "--tailnet-allow-identified";
            tailscale = {
              enable = cfg.tailscale.enable;
              hostname = cfg.tailscale.hostname;
              allowTailnetMembers = cfg.tailscale.enable && cfg.tailscale.allowTailnetMembers;
            };
          };

          home.activation.rexEnableLinger = lib.mkIf cfg.enableLinger (
            lib.hm.dag.entryBetween [ "rexLingerNotice" ] [ "writeBoundary" ] ''
              /usr/bin/sudo /usr/bin/loginctl enable-linger "$USER" || true
            ''
          );
        })
      ];
    };
}
