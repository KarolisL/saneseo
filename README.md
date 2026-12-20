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

### Your own plugins

An absolute directory is a valid source. Paseo runs the plugin from that folder,
so pass a content-addressed copy from your flake: it follows your edits and is
reinstalled whenever its store path changes.

```nix
programs.paseo.plugins = [
  {
    id = "my-plugin";
    source = "${builtins.path { path = ./paseo-plugins/my-plugin; name = "my-plugin"; }}";
  }
];
```

Directory sources are not audited (there is no commit to seal); they are your own code.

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

## Installing with `nix profile`

```sh
nix profile install git+ssh://git@github.com/KarolisL/saneseo#paseo        # audited paseo CLI
nix profile install git+ssh://git@github.com/KarolisL/saneseo#audit-tools  # audit-plugin, audit-paseo, update-all
```

`#paseo` only evaluates if this flake's locked paseo commit has a CLEAN seal in
`audits/paseo/`. The audit tools operate on a saneseo checkout: run them from
inside it, or set `SANESEO_ROOT`. (The NixOS/darwin/home-manager modules are
not profile-installable; import them from your system flake.)
