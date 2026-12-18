# Pinned catalog of third-party plugins, enabled via
# `programs.paseo.verifiedPlugins.<name>.enable = true`.
# Each entry pins a git commit; bump `ref` deliberately after reviewing the diff.
# Plugins are trusted, unsandboxed code.
{
  better-paseo = {
    source = "github:RoundRedDot/better-paseo";
    id = "better-paseo";
    ref = "552ff37ebb9884f52371b333382063ef82e35303";
  };
  sidebar-organizer = {
    source = "github:pedrozimmermannsoares/paseo-sidebar-organizer";
    id = "paseo-sidebar-organizer";
    ref = "c116fc32beb72b9d5f93e0d68d932671da458a5e";
  };
}
