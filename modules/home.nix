# home-manager module: install the Paseo CLI and declaratively manage plugins.
{ paseo }:
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.programs.paseo;

  pluginType = lib.types.submodule {
    options = {
      source = lib.mkOption {
        type = lib.types.str;
        description = "Registry owner/slug, npm:/github:/git source, or absolute directory.";
      };
      id = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Runtime plugin ID. Defaults to the last path segment of source.";
      };
      ref = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Git branch, tag, or commit.";
      };
    };
  };

  catalog = import ./verified-plugins.nix;
  verified = lib.mapAttrsToList (name: v: v // { inherit name; }) (
    lib.filterAttrs (_: v: v.enable) (
      lib.mapAttrs (name: v: catalog.${name} // { inherit (v) enable; ref = if v.ref != null then v.ref else catalog.${name}.ref; }) cfg.verifiedPlugins
    )
  );
  allPlugins = cfg.plugins ++ map (v: removeAttrs v [ "enable" "name" ]) verified;

  normalize = p: if builtins.isString p then { source = p; } else p;

  idOf =
    p:
    if p.id != null then
      p.id
    else
      lib.last (lib.splitString "/" (lib.head (lib.splitString "@" (lib.removePrefix "npm:" p.source))));

  # Directory sources run in place from that folder, so installing "if absent" would leave
  # an old path installed after the source moves (a new store path on every content change).
  # For those, compare the installed path and reinstall when it differs.
  installLine =
    raw:
    let
      p = normalize raw;
      full = { id = null; ref = null; } // p;
      id = idOf full;
      isDirectory = lib.hasPrefix "/" full.source;
      installCmd = ''
        echo "paseo: installing plugin ${full.source}"
        ${cfg.cli} plugin install ${lib.escapeShellArg full.source} \
          ${lib.optionalString (full.id != null) "--id ${lib.escapeShellArg full.id}"} \
          ${lib.optionalString (full.ref != null) "--ref ${lib.escapeShellArg full.ref}"} \
          || echo "paseo: failed to install ${full.source}" >&2
      '';
    in
    if isDirectory then
      ''
        installed=$(${cfg.cli} plugin ls --json 2>/dev/null \
          | jq -r --arg id ${lib.escapeShellArg id} '.[] | select(.id == $id) | .path' || true)
        if [ "$installed" != ${lib.escapeShellArg full.source} ]; then
          if [ -n "$installed" ]; then
            echo "paseo: plugin ${id} moved ($installed), reinstalling"
            ${cfg.cli} plugin remove ${lib.escapeShellArg id} \
              || echo "paseo: failed to remove ${id}" >&2
          fi
          ${installCmd}
        fi
      ''
    else
      ''
        if ! ${cfg.cli} plugin ls 2>/dev/null | grep -qw ${lib.escapeShellArg id}; then
          ${installCmd}
        fi
      '';
in
{
  options.programs.paseo = {
    enable = lib.mkEnableOption "the Paseo CLI and plugin management";

    package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = paseo.packages.${pkgs.stdenv.hostPlatform.system}.paseo;
      defaultText = "paseo.packages.<system>.paseo";
      description = "Paseo package to install. Set to null to not install one (e.g. when the CLI comes from elsewhere).";
    };

    cli = lib.mkOption {
      type = lib.types.str;
      default = if cfg.package != null then "${cfg.package}/bin/paseo" else "paseo";
      defaultText = "\${package}/bin/paseo, or \"paseo\" from PATH when package is null";
      description = "paseo CLI used by plugin installation on activation.";
    };

    home = lib.mkOption {
      type = lib.types.str;
      default = "${config.home.homeDirectory}/.paseo";
      defaultText = "~/.paseo";
      description = "Paseo home (daemon state and config.json).";
    };

    verifiedPlugins = lib.mkOption {
      default = { };
      description = "Pinned third-party plugins; set `<name>.enable = true`. Available: ${lib.concatStringsSep ", " (lib.attrNames catalog)}.";
      type = lib.types.submodule { options = lib.mapAttrs (
      name: _:
      lib.mkOption {
        default = { };
        description = "Pinned third-party plugin ${name} (${catalog.${name}.source}).";
        type = lib.types.submodule {
          options = {
            enable = lib.mkEnableOption name;
            ref = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Override the pinned git ref.";
            };
          };
        };
      }
    ) catalog; };
    };

    plugins = lib.mkOption {
      type = lib.types.listOf (lib.types.either lib.types.str pluginType);
      default = [ ];
      example = [
        "acme/review"
        { source = "github:owner/repo"; ref = "main"; }
      ];
      description = ''
        Plugins to install on activation. Plugins are trusted, unsandboxed
        code. Listing any enables `pluginsEnabled` in config.json. Removing
        an entry does not uninstall it (use `paseo plugin remove <id>`).

        An absolute directory source is reinstalled when its path changes, so
        pass a content-addressed copy to follow edits:
        `source = "''${builtins.path { path = ./my-plugin; name = "my-plugin"; }}";`
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # A pin is only usable if a CLEAN audit for that exact commit is committed
    # under audits/ (produced by scripts/audit-plugin).
    assertions = lib.optional (cfg.package != null && cfg.package == paseo.packages.${pkgs.stdenv.hostPlatform.system}.paseo && paseo ? rev) {
      assertion = builtins.pathExists (../audits + "/paseo/${paseo.rev}.md") && lib.hasInfix "\nVERDICT: CLEAN\n" (builtins.readFile (../audits + "/paseo/${paseo.rev}.md"));
      message = "saneseo: no CLEAN audit for paseo at ${paseo.rev}. Run scripts/audit-paseo ${paseo.rev}";
    } ++ map (
      v:
      let
        seal = ../audits + "/${v.name}/${v.ref}.md";
      in
      {
        assertion = builtins.pathExists seal && lib.hasInfix "\nVERDICT: CLEAN\n" (builtins.readFile seal);
        message = "saneseo: no CLEAN audit for ${v.name} at ${v.ref}. Run scripts/audit-plugin ${v.name} ${v.ref}";
      }
    ) verified;

    home.packages = lib.optional (cfg.package != null) cfg.package;

    home.activation.paseoPlugins = lib.mkIf (allPlugins != [ ]) (
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        export PATH=${lib.makeBinPath [ pkgs.jq pkgs.gnugrep pkgs.coreutils ]}:$PATH
        export PASEO_HOME=${lib.escapeShellArg cfg.home}
        mkdir -p "$PASEO_HOME"
        conf="$PASEO_HOME/config.json"
        [ -f "$conf" ] || echo '{}' > "$conf"
        if [ "$(jq -r '.pluginsEnabled // false' "$conf")" != "true" ]; then
          jq '.pluginsEnabled = true' "$conf" > "$conf.tmp" && mv "$conf.tmp" "$conf"
          echo "paseo: enabled plugins in $conf (run 'paseo reload' if the daemon is running)"
        fi
        ${lib.concatMapStrings installLine allPlugins}
      ''
    );
  };
}
