{
  pkgs,
  lib,
  ...
}: let
  sources = removeAttrs (import ./npins) ["__functor"];

  build = name: src:
    pkgs.vimUtils.buildVimPlugin {
      pname = lib.replaceStrings ["."] ["-"] name;
      version = src.revision;
      inherit src;
    };

  plugins = lib.mapAttrs' (name: src: let
    plugin = build name src;
  in
    lib.nameValuePair plugin.pname plugin)
  sources;
in
  plugins
  // {
    # Use the Lean grammar's own highlights, not minimal.nvim's override.
    minimal-nvim = plugins.minimal-nvim.overrideAttrs (old: {
      postPatch =
        (old.postPatch or "")
        + ''
          rm -f after/queries/lean/highlights.scm
        '';
    });
  }
