# ==================================================================================================
# statusline Home Manager Module
# ==================================================================================================

{
  packageFor,
}:

{
  config,
  pkgs,
  lib,
  ...
}:

let
  cfg = config.programs.statusline;
  toml = pkgs.formats.toml { };
in
{
  # ------------------------------------------------------------------------------------------------
  # Module Options
  # ------------------------------------------------------------------------------------------------
  options.programs.statusline = {
    enable = lib.mkEnableOption "statusline";

    package = lib.mkOption {
      type = lib.types.package;
      default = packageFor pkgs;
      defaultText = lib.literalMD "statusline from this flake";
      description = "Package that provides the `statusline` command.";
    };

    settings = lib.mkOption {
      inherit (toml) type;
      default = { };
      description = "Configuration written to `statusline/config.toml` under XDG config.";
    };
  };

  # ------------------------------------------------------------------------------------------------
  # Module Config
  # ------------------------------------------------------------------------------------------------
  config = lib.mkIf cfg.enable {
    home.packages = [ cfg.package ];

    xdg.configFile."statusline/config.toml" = lib.mkIf (cfg.settings != { }) {
      source = toml.generate "statusline-config.toml" cfg.settings;
    };
  };
}
