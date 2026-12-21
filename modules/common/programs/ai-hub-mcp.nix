# MCP servers hosted on ai-hub, under one name in every client: Claude Code
# loads them from a plugin named ai-hub (plugin:ai-hub:<name>); Codex and
# agy, which have no plugin namespace, name them ai-hub-<name>
# (clb.aiHub.mcpName). Home Manager's programs.claude-code.mcpServers would
# put them in its own plugin, named claude-code-home-manager.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.clb.aiHub;
  json = pkgs.formats.json { };
  plugin = pkgs.runCommand "ai-hub-claude-plugin" { } ''
    install -Dm644 ${json.generate "plugin.json" { name = "ai-hub"; }} $out/.claude-plugin/plugin.json
    install -Dm644 ${json.generate "mcp.json" { mcpServers = cfg.claudeMcpServers; }} $out/.mcp.json
  '';
in
{
  _class = "homeManager";

  options.clb.aiHub = {
    claudeMcpServers = lib.mkOption {
      type = lib.types.attrsOf json.type;
      default = { };
      description = "Claude Code MCP servers (.mcp.json entries) in the ai-hub plugin.";
    };
    mcpName = lib.mkOption {
      type = lib.types.functionTo lib.types.str;
      readOnly = true;
      default = name: "ai-hub-${name}";
      description = "Name of an ai-hub MCP server in Codex and agy.";
    };
  };

  config = lib.mkIf (cfg.claudeMcpServers != { }) {
    programs.claude-code.plugins = [ plugin ];
  };
}
