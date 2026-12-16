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

  # Requires /dev/net/tun passed into the LXC on Proxmox (e.g. `pct set <vmid> --dev0 /dev/net/tun`).
  services.tailscale = {
    enable = true;
    openFirewall = true;
    extraSetFlags = [ "--operator=${config.clb.host.user}" ];
  };

  # Direct access to t3-serve (home.nix) from the LAN and the tailnet.
  networking.firewall.allowedTCPPorts = [ 3773 ];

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
