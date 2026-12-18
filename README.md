# saneseo

Nix modules for [Paseo](https://github.com/getpaseo/paseo).

- `homeManagerModules.default` — `programs.paseo`: install the CLI, declare plugins.
- `darwinModules.default` — `services.paseo`: optional launchd daemon and a
  Caddy reverse proxy bound to a VPN hostname. macOS only (no-op elsewhere).

```nix
# flake inputs
saneseo.url = "github:KarolisL/saneseo";

# nix-darwin
imports = [ inputs.saneseo.darwinModules.default ];
services.paseo = {
  enable = true;
  user = "me";
  daemon = { enable = true; port = 6768; hostnames = [ ".example.net" ]; };
  caddy = { enable = true; hostname = "myhost.example.net"; };
};

# home-manager
imports = [ inputs.saneseo.homeManagerModules.default ];
programs.paseo = {
  enable = true;
  # package = null;   # CLI provided elsewhere
  plugins = [ "owner/slug" { source = "github:owner/repo"; ref = "main"; } ];
};
```

Plugins are trusted, unsandboxed code; only list sources you have read.
Removing a plugin from the list does not uninstall it.

## Verified plugins

Pinned (by commit) third-party plugins, enabled by name:

```nix
programs.paseo.verifiedPlugins.better-paseo.enable = true;
programs.paseo.verifiedPlugins.sidebar-organizer.enable = true;
```

The catalog is `modules/verified-plugins.nix`; override a pin with `.ref`.

## Updating

`scripts/update-all [--dry-run] [--no-paseo] [--only <name>] [--consumer <dir>]`
audits paseo and every verified plugin at upstream HEAD, seals the clean ones
under `audits/` (staged, not committed), and moves the pins. Then review,
commit, push, and run `nix flake update saneseo` in the consumer.
