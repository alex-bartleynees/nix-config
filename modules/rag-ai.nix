{
  nixosConfig =
    { inputs, ... }:
    {
      imports = [ inputs.rag-ai.nixosModules.default ];
    };

  homeConfig =
    { inputs, ... }:
    {
      imports = [ inputs.rag-ai.homeManagerModules.default ];
    };
}
