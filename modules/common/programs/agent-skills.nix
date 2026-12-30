{
  config,
  lib,
  inputs,
  ...
}:

let
  mattPocockSkills = {
    # Engineering
    "ask-matt" = false;
    "code-review" = true;
    "codebase-design" = false;
    "diagnosing-bugs" = false;
    "domain-modeling" = true;
    "grill-with-docs" = true;
    "implement" = true;
    "implement-spec" = true;
    "improve-codebase-architecture" = true;
    "pr" = false; # maintained in clb-skills
    "prototype" = true;
    "research" = true;
    "retro" = true;
    "setup-matt-pocock-skills" = true;
    "tdd" = true;
    "to-spec" = true;
    "to-tickets" = true;
    "triage" = true;
    "wayfinder" = true;
    "wizard" = false;

    # Productivity
    "grill-me" = true;
    "grilling" = true;
    "handoff" = true;
    "teach" = true;
    "to-questionnaire" = false;
    "wait-what" = true;
    "writing-for-agents" = true;
  };

  enabledMattPocockSkills = lib.attrNames (lib.filterAttrs (_: enabled: enabled) mattPocockSkills);
  # Restrict discovery to enabled skills so overrides in clb-skills (e.g. `pr`) do not collide in the catalog.
  mattPocockNameRegex = "^(${lib.concatMapStringsSep "|" lib.escapeRegex enabledMattPocockSkills})$";

in
{
  _class = "homeManager";

  imports = [ inputs.agent-skills.homeManagerModules.default ];

  # Nix cannot fetch HQ's SHA-256 Git repository as a flake input.
  home.file =
    lib.genAttrs
      [
        ".agents/skills/ls-timesheet"
        ".claude/skills/ls-timesheet"
        ".codex/skills/ls-timesheet"
      ]
      (_: {
        source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/dev/me/hq/.agents/skills/ls-timesheet";
      });

  programs.agent-skills = {
    enable = true;
    sources.matt-pocock-engineering = {
      input = "matt-pocock-skills";
      subdir = "skills/engineering";
      filter.nameRegex = mattPocockNameRegex;
    };
    sources.matt-pocock-productivity = {
      input = "matt-pocock-skills";
      subdir = "skills/productivity";
      filter.nameRegex = mattPocockNameRegex;
    };
    sources.linear-cli = {
      input = "linear-cli-skills";
      subdir = "skills";
    };
    sources.cloudflare-security-audit = {
      input = "cloudflare-security-audit-skills";
      subdir = "skills";
    };
    sources.clb = {
      input = "clb-skills";
      subdir = "skills";
    };
    skills = {
      # Set individual Matt Pocock skills to true as needed.
      enable = enabledMattPocockSkills;
      enableAll = [
        "cloudflare-security-audit"
        "clb"
      ];
      # Inject attribution and relationship rules right after the frontmatter so they take priority.
      explicit.linear-cli = {
        from = "linear-cli";
        path = "linear-cli";
        transform =
          { original, dependencies }:
          let
            sep = "\n---\n";
            parts = lib.splitString sep original;
            description = "Required for all Linear operations. Use whenever creating, updating, searching, or commenting on tickets, issues, projects, or bugs in Linear. Applies to both CLI and MCP operations. Contains mandatory attribution and formatting rules.";
            # Strip upstream descriptions and their indented continuations before adding one override.
            frontmatter = lib.concatStrings (
              builtins.filter builtins.isString (
                builtins.split "\ndescription:[^\n]*(\n[ \t]+[^\n]*)*" (lib.head parts)
              )
            );
            rule = ''

              > **Required:** Every issue description, comment, or other text you post to Linear must begin with this callout, filled in with your agent name and model version (e.g. `Claude Opus 5.5`, `GPT 6.1 Terra`):

              ```markdown
              > [!NOTE]
              > 🤖 **Posted by <Agent> on behalf of Clayton**
              ```

              > **Required:** Set parent, sub-issue, blocking, and related issues only through Linear's native fields (`--parent`, `linear issue relation add`), and keep descriptions about the work itself. Linear shows these relationships in the issue sidebar, so a description section listing them (e.g. "Prerequisites", "Blocked by", "Sub-issues") is noise.

              > **Required:** Before opening a bug issue, offer to search for existing ones: `linear issue query --all-teams --search "<key terms>"`. Results include completed and canceled issues. Report duplicates (comment there instead of filing), closed fixes the bug regresses (link with `linear issue relation add`), and past decisions relevant to the bug.

              **Create a label inside a label group.** `linear label create` has no parent flag. Look up the group's ID, then create the label with `linear api`:

              ```bash
              linear api '{ issueLabels(first: 50, filter: {isGroup: {eq: true}}) { nodes { id name } } }'
              linear api --variable parent=<group-id> --variable name=<label> \
                'mutation($parent: String!, $name: String!) { issueLabelCreate(input: {name: $name, parentId: $parent}) { success issueLabel { id name } } }'
              ```
            '';
          in
          frontmatter
          + "\ndescription: ${description}"
          + sep
          + rule
          + lib.concatStringsSep sep (lib.tail parts)
          + dependencies;
      };
    };
    targets = {
      agents.enable = true;
      claude.enable = true;
      codex.enable = true;
    };
  };
}
