# nix-darwin module: optional Paseo package, launchd daemon, and a Caddy
# reverse proxy exposing the daemon on a VPN interface (e.g. NetBird).
# Everything is a no-op on non-darwin hosts.
{ paseo }:
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.paseo;
  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
  listen = "${cfg.daemon.address}:${toString cfg.daemon.port}";
  home = cfg.homeDir;
in
{
  options.services.paseo = {
    enable = lib.mkEnableOption "Paseo system integration (launchd daemon and/or Caddy proxy)";

    package = lib.mkOption {
      type = lib.types.package;
      default = paseo.packages.${pkgs.stdenv.hostPlatform.system}.paseo;
      defaultText = "paseo.packages.<system>.paseo";
      description = "Paseo package providing `paseo-server`.";
    };

    installPackage = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Add the package to environment.systemPackages. (For per-user install use the home-manager module.)";
    };

    user = lib.mkOption {
      type = lib.types.str;
      description = "User the daemon runs as.";
    };

    homeDir = lib.mkOption {
      type = lib.types.str;
      default = "/Users/${cfg.user}";
      defaultText = "/Users/<user>";
      description = "Home directory of `user`.";
    };

    daemon = {
      enable = lib.mkEnableOption "a launchd daemon running `paseo-server` at boot";
      address = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1";
        description = "Listen address.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = 6767;
        description = "Listen port.";
      };
      hostnames = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ ".example.net" ];
        description = ''
          Host header values the daemon accepts (DNS-rebinding protection,
          PASEO_HOSTNAMES). Required when reached through a proxy under a
          non-local name; a leading dot matches subdomains.
        '';
      };
      environment = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        example = {
          OPENIDEA_PUBLIC_HOST = "myhost.example.net";
        };
        description = ''
          Extra environment variables for the daemon, which its plugins inherit. The
          fixed variables (HOME, PASEO_HOME, PASEO_LISTEN, PATH) cannot be overridden.
        '';
      };
      logDir = lib.mkOption {
        type = lib.types.str;
        default = "${home}/Library/Logs";
        defaultText = "<homeDir>/Library/Logs";
        description = "Directory for paseo.log / paseo.err.log. Must be writable by `user`.";
      };
    };

    caddy = {
      enable = lib.mkEnableOption "a Caddy reverse proxy bound to a VPN hostname (macOS only)";
      hostname = lib.mkOption {
        type = lib.types.str;
        example = "myhost.example.net";
        description = ''
          FQDN to bind. Resolved through the macOS system resolver at start,
          so it binds only that interface; the service waits until it resolves.
        '';
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = 1111;
        description = "Listen port. Not 80: OrbStack binds *:80 and conflicts with a specific-IP bind.";
      };
      reverseProxy = lib.mkOption {
        type = lib.types.str;
        default = listen;
        defaultText = "daemon address:port";
        description = "Upstream to proxy to.";
      };
    };
  };

  config = lib.mkIf (cfg.enable && isDarwin) (
    lib.mkMerge [
      # The default package is only usable if audits/paseo/<rev>.md holds a CLEAN
      # seal for the exact upstream commit (scripts/audit-paseo).
      (lib.mkIf ((cfg.daemon.enable || cfg.installPackage) && cfg.package == paseo.packages.${pkgs.stdenv.hostPlatform.system}.paseo && paseo ? rev) {
        assertions = [
          {
            assertion =
              builtins.pathExists (../audits + "/paseo/${paseo.rev}.md")
              && lib.hasInfix "\nVERDICT: CLEAN\n" (builtins.readFile (../audits + "/paseo/${paseo.rev}.md"));
            message = "saneseo: no CLEAN audit for paseo at ${paseo.rev}. Run scripts/audit-paseo ${paseo.rev}";
          }
        ];
      })

      (lib.mkIf cfg.installPackage { environment.systemPackages = [ cfg.package ]; })

      # `command` (not serviceConfig.ProgramArguments): nix-darwin wraps it in
      # `/bin/wait4path /nix/store && exec ...`. At boot launchd loads jobs
      # before /nix is mounted; with a bare store path it exits 78 and never
      # retries.
      (lib.mkIf cfg.daemon.enable {
        launchd.daemons.paseo = {
          command = "${cfg.package}/bin/paseo-server";
          serviceConfig = {
            Label = "local.paseo";
            EnvironmentVariables = cfg.daemon.environment // {
              HOME = home;
              PASEO_HOME = "${home}/.paseo";
              PASEO_LISTEN = listen;
              PATH = "${home}/.nix-profile/bin:/etc/profiles/per-user/${cfg.user}/bin:/run/current-system/sw/bin:/usr/bin:/bin:/usr/sbin:/sbin";
            }
            // lib.optionalAttrs (cfg.daemon.hostnames != [ ]) {
              PASEO_HOSTNAMES = lib.concatStringsSep "," cfg.daemon.hostnames;
            };
            UserName = cfg.user;
            RunAtLoad = true;
            KeepAlive = true;
            ProcessType = "Background";
            # Not /var/log: the job runs as `user`, and xpcproxy aborts the
            # spawn (exit 78) if it cannot open these paths as that user.
            StandardOutPath = "${cfg.daemon.logDir}/paseo.log";
            StandardErrorPath = "${cfg.daemon.logDir}/paseo.err.log";
          };
        };
      })

      (lib.mkIf cfg.caddy.enable (
        let
          c = cfg.caddy;
          caddyfile = pkgs.writeText "Caddyfile" ''
            {
              admin off
            }

            http://${c.hostname}:${toString c.port} {
              bind ${c.hostname}
              reverse_proxy ${c.reverseProxy}
            }
          '';
        in
        {
          # Plain HTTP: traffic inside a WireGuard mesh is already encrypted.
          # At boot the VPN DNS is not up yet and caddy would exit EX_CONFIG
          # (launchd then parks the job), so the wrapper waits for the name
          # to resolve via the system resolver (dscacheutil).
          launchd.daemons.caddy = {
            command = "${pkgs.writeShellScript "caddy-start" ''
              echo "waiting for ${c.hostname} to resolve..." >&2
              until dscacheutil -q host -a name ${c.hostname} | grep -q ip_address; do
                sleep 2
              done
              exec ${pkgs.caddy}/bin/caddy run --config ${caddyfile} --adapter caddyfile
            ''}";
            serviceConfig = {
              Label = "local.caddy";
              EnvironmentVariables.HOME = "/var/lib/caddy";
              RunAtLoad = true;
              KeepAlive = true;
              ProcessType = "Background";
              StandardOutPath = "/var/log/caddy.log";
              StandardErrorPath = "/var/log/caddy.err.log";
            };
          };
        }
      ))
    ]
  );
}
