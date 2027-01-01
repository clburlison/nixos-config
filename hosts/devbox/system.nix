# Host override file for devbox (system): Proxmox LXC workstation, x86_64.
{
  config,
  modulesPath,
  pkgs,
  ...
}:

{
  _class = "nixos";

  imports = [
    (modulesPath + "/virtualisation/proxmox-lxc.nix")
  ];

  environment.systemPackages = [ pkgs.git ];

  virtualisation.docker.enable = true;

  # Playwright's downloaded Chromium and WebKit browsers run through nix-ld.
  # WebKit needs an EGL display; with no GPU in the LXC, Mesa falls back to
  # software rendering through the vendor file under /run/opengl-driver.
  hardware.graphics.enable = true;

  # Libraries for those browsers. Merges with the base nix-ld set.
  programs.nix-ld.libraries = with pkgs; [
    # Chromium
    alsa-lib
    at-spi2-atk
    at-spi2-core
    atk
    cairo
    cups
    dbus
    expat
    glib
    libdrm
    libgbm
    libx11
    libxcb
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxkbcommon
    libxrandr
    nspr
    nss
    pango
    systemd
    # WebKit
    enchant
    flite
    fontconfig
    freetype
    gdk-pixbuf
    graphene
    gst_all_1.gst-plugins-bad
    gst_all_1.gst-plugins-base
    gst_all_1.gstreamer
    gtk4
    harfbuzz
    harfbuzzFull
    hyphen
    icu74
    lcms2
    libavif
    libepoxy
    libevent
    libgcrypt
    libglvnd
    libgpg-error
    libjpeg8
    libmanette
    libopus
    libpng
    libpsl
    libsecret
    libtasn1
    libwebp
    libxml2_13
    libxslt
    nghttp2
    sqlite
    vulkan-loader
    wayland
    woff2
    zlib
  ];

  # claude-code and codex come from nixpkgs-master, and their wrappers
  # prepend master's alsa-lib to LD_LIBRARY_PATH. Every shell an agent
  # starts inherits it; built against a newer glibc, it shadows the nix-ld
  # libraries above and stops Playwright's browsers. Drop only that entry
  # when a shell starts: the agent processes keep their own copy, and paths
  # a dev shell adds later are untouched.
  environment.etc.zshenv.text = ''
    if [[ -n ''${LD_LIBRARY_PATH-} ]]; then
      LD_LIBRARY_PATH=''${(j.:.)''${(@)''${(s.:.)LD_LIBRARY_PATH}:#*-alsa-lib-*/lib}}
      if [[ -n $LD_LIBRARY_PATH ]]; then export LD_LIBRARY_PATH; else unset LD_LIBRARY_PATH; fi
    fi
  '';
  environment.shellInit = ''
    if [ -n "''${LD_LIBRARY_PATH-}" ]; then
      __ldp=
      __ifs=$IFS
      IFS=:
      for __dir in $LD_LIBRARY_PATH; do
        case $__dir in
          *-alsa-lib-*/lib) ;;
          *) __ldp=''${__ldp:+$__ldp:}$__dir ;;
        esac
      done
      IFS=$__ifs
      if [ -n "$__ldp" ]; then LD_LIBRARY_PATH=$__ldp; export LD_LIBRARY_PATH; else unset LD_LIBRARY_PATH; fi
      unset __ldp __ifs __dir
    fi
  '';
  programs.fish.shellInit = ''
    if set -q LD_LIBRARY_PATH
      set -l kept (string split : -- $LD_LIBRARY_PATH | string match -v -r -- '-alsa-lib-[^/]*/lib$')
      if test (count $kept) -gt 0
        set -gx LD_LIBRARY_PATH (string join : -- $kept)
      else
        set -e LD_LIBRARY_PATH
      end
    end
  '';

  # Requires /dev/net/tun passed into the LXC on Proxmox (e.g. `pct set <vmid> --dev0 /dev/net/tun`).
  services.tailscale = {
    enable = true;
    openFirewall = true;
    extraSetFlags = [ "--operator=${config.clb.host.user}" ];
  };

  # Direct access to t3-serve (home.nix) from the LAN and the tailnet.
  networking.firewall.allowedTCPPorts = [ 3773 ];

  # Port 4400 from the homelab proxy (`edge`) only.
  networking.firewall.extraCommands = ''
    iptables -w -A nixos-fw -p tcp -s 192.168.10.8 --dport 4400 -j nixos-fw-accept
  '';

  users.users.${config.clb.host.user} = {
    extraGroups = [ "docker" ];
    linger = true;
  };

  # The host's one secret, the op-agents service account token
  # (docs/op-agents.md), encrypted to this container's SSH host key.
  sops.defaultSopsFile = ./secrets.yaml;

  clb.opAgents.secrets = {
    claude-mem-api-key = {
      reference = "op://Agents/km6jcvd4csynqybiycznsd4tly/credential";
      owner = config.clb.host.user;
    };
    cliproxyapi-api-key = {
      reference = "op://Agents/oznsh5skngt2wqoezgk6gprrwa/credential";
      owner = config.clb.host.user;
    };
    obot-api-key = {
      reference = "op://Agents/rix6nb7vcyaog5agivxwgzgtxy/credential";
      owner = config.clb.host.user;
    };
  };

  system.stateVersion = "26.05";
}
