{
  homeConfig =
    {
      inputs,
      lib,
      homeDirectory,
      ...
    }:
    {
      imports = [ inputs.wiki-agents.homeManagerModules.default ];

      services.wiki-agents = {
        vaults = lib.mkDefault [ "${homeDirectory}/Documents/obsidian-vault" ];
        host = lib.mkDefault "127.0.0.1";
        port = lib.mkDefault 4320;
        watchPollMs = lib.mkDefault 2000; # vault mounts don't report changes
      };
    };
}
