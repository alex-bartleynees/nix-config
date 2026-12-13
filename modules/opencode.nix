{
  homeConfig =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.opencode;
    in
    {
      options.opencode = {
        enable = lib.mkEnableOption "OpenCode AI assistant";

        enableSandbox = lib.mkOption {
          type = lib.types.bool;
          default = pkgs.stdenv.hostPlatform.isLinux;
          description = "Enable landrun sandbox for OpenCode (Linux only).";
        };

        workspaceDirs = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = ''
            Extra directories to grant read-write-execute access to. Definitions
            are merged with the base workspace directories set by this module.
          '';
        };
      };

      config = lib.mkIf cfg.enable {
        opencode.workspaceDirs = [
          "$HOME/workspaces"
          "$HOME/.config/nix-config"
          "$HOME/Documents"
        ];

        home.packages = [
          # OpenCode wrapper - sandboxed or direct based on config
          (pkgs.writeShellScriptBin "opencode" (
            if cfg.enableSandbox && pkgs.stdenv.hostPlatform.isLinux then
              ''
                # Create config directories if they don't exist
                mkdir -p "$HOME/.config/opencode"
                mkdir -p "$HOME/.cache/opencode"
                mkdir -p "$HOME/.local/share/opencode/log"
                mkdir -p "$HOME/.local/state/opencode"
                mkdir -p "$HOME/.t3"
                touch "$HOME/.gitconfig"

                # Global skill locations OpenCode searches
                mkdir -p "$HOME/.config/opencode/skills"
                mkdir -p "$HOME/.claude/skills"
                mkdir -p "$HOME/.agents/skills"

                # Create workspace directories if they don't exist
                ${lib.concatMapStringsSep "\n" (dir: ''mkdir -p "${dir}"'') (
                  builtins.filter (d: !(lib.hasPrefix "$HOME" d)) cfg.workspaceDirs
                )}

                DEV_RW="/dev/null,/dev/tty"
                [ -t 0 ] && DEV_RW="$DEV_RW,/dev/stdin"
                [ -t 1 ] && DEV_RW="$DEV_RW,/dev/stdout"
                [ -t 2 ] && DEV_RW="$DEV_RW,/dev/stderr"

                # Run opencode with landrun sandbox
                # HERDR_AGENT tells herdr which agent this is, since landrun
                # hides the real opencode process from host /proc.
                exec env HERDR_AGENT=opencode ${pkgs.landrun}/bin/landrun \
                  --best-effort \
                  --rox /nix/store,/usr,/run/current-system \
                  --ro /dev,/etc,/sys,/proc \
                  --rw "$DEV_RW" \
                  --ro "$HOME/.gitconfig" \
                  --rw "$HOME/.config/opencode,$HOME/.cache/opencode,$HOME/.local/share/opencode,$HOME/.local/state/opencode,$HOME/.t3" \
                  --rwx "$HOME/.config/opencode/skills" \
                  --rox "$HOME/.claude/skills,$HOME/.agents/skills" \
                  ${lib.concatMapStringsSep " " (dir: ''--rwx "${dir}"'') cfg.workspaceDirs} \
                  --rwx /tmp \
                  --unrestricted-network \
                  --env HOME \
                  --env PATH \
                  --env XDG_CONFIG_HOME \
                  --env XDG_CACHE_HOME \
                  --env XDG_STATE_HOME \
                  --env USER \
                  --env TERM \
                  --env LANG \
                  --env LC_ALL \
                  -- \
                  ${pkgs.opencode}/bin/opencode "$@"
              ''
            else
              ''
                # Run opencode directly without sandboxing
                exec ${pkgs.opencode}/bin/opencode "$@"
              ''
          ))
        ];
      };
    };
}
