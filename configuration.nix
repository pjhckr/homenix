# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{ config, pkgs, ... }:


{
  imports =
    [ # Include the results of the hardware scan.
      ./hardware-configuration.nix
      ./kubernetes.nix
    ];

  sops.defaultSopsFile = ./secrets.yaml;
  sops.defaultSopsFormat = "yaml";
  sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];

  sops.secrets.qbittorrent_pbkdf2 = {};
  sops.secrets.gluetun_wireguard_private_key = {};
  sops.secrets.email = {};
  sops.secrets.caddy_cloudflare_token = {};


  # Mosquitto secrets — need owner for passwordFile access
  sops.secrets.mosquitto_z2m = { owner = "mosquitto"; };
  sops.secrets.mosquitto_ha = { owner = "mosquitto"; };
  sops.secrets.mosquitto_dongle = { owner = "mosquitto"; };
  sops.secrets.mosquitto_homebridge = { owner = "mosquitto"; };

  # Templates — generate env files with secrets injected at activation
  sops.templates."caddy_env".content = ''
    CADDY_CLOUDFLARE_TOKEN=${config.sops.placeholder.caddy_cloudflare_token}
    CADDY_EMAIL=${config.sops.placeholder.email}
  '';

  sops.templates."z2m_env".content = ''
    ZIGBEE2MQTT_CONFIG_MQTT_PASSWORD=${config.sops.placeholder.mosquitto_z2m}
  '';


  # Bootloader.
  boot = {
    initrd.systemd.enable = true;
    blacklistedKernelModules = [ "ee1004" "pnd2_edac" "ucsi_acpi" ];
    kernelParams = [ "i915.enable_guc=2" "pcie_aspm=off" ];
    tmp.cleanOnBoot = true;
    loader = { 
      timeout = 0;
      systemd-boot = {
        enable = true;	
        configurationLimit = 5;
      };
    };
    kernelPackages = pkgs.linuxPackages_latest;
    kernel.sysctl = {
      "net.core.rmem_max" = 7500000;
      "net.core.wmem_max" = 7500000;
      # --- Additional tuning for a home server with Tailscale + qBittorrent ---
      # Increases the default socket receive/send buffers.
      "net.core.rmem_default" = 1048576;
      "net.core.wmem_default" = 1048576;

      # Larger TCP read/write buffer range; helps Jellyfin streaming and torrents.
      "net.ipv4.tcp_rmem" = "4096 1048576 7500000";
      "net.ipv4.tcp_wmem" = "4096 1048576 7500000";
 
      # Reduces TIME_WAIT sockets faster; useful for a busy reverse-proxy (Caddy).
      "net.ipv4.tcp_tw_reuse" = 1;

      # Increase the listen backlog for Caddy / Home Assistant under load.
      "net.core.somaxconn" = 1024;

      # BBR congestion control improves throughput on fast links (works well with Tailscale).
      "net.core.default_qdisc" = "fq";
      "net.ipv4.tcp_congestion_control" = "bbr";
    };
  };

  # ============================================================
  # NETWORKING
  # ============================================================

  networking.hostName = "homenix";
  networking.useNetworkd = true;
  networking.networkmanager.enable = false;
  systemd.network.enable = true;

  # Do not delay boot waiting for interfaces
  systemd.network.wait-online.enable = false;

  # Use default DHCP which automatically accepts IP and DNS from your router
  networking.useDHCP = false;
  networking.interfaces.enp2s0.ipv4.addresses = [{
    address = "192.168.10.100";
    prefixLength = 24;
  }];
  networking.defaultGateway = {
    address = "192.168.10.1";
    interface = "enp2s0";
  };
  networking.nameservers = [ "192.168.10.1" ];

  networking.nftables.enable = true;
  networking.firewall = {
    enable = true;
    trustedInterfaces = [ "tailscale0" ];
    allowedTCPPorts = [ 
                        443 
                        1883 
                        8083 
                        51867 # apple homekit - homebridge
                        6466 # android tv service v2 - homebridge 
                        6467 # android tv pairing - homebridge
                      ];
    allowedTCPPortRanges = [
                             { from = 51868; to = 51968; } # homebridge standalone accosories
                           ];
    allowedUDPPorts = [ 
                        config.services.tailscale.port 
                        443 
                        5353 # mdns - homebridge
                        69 
                        9 # wake on lan - homebridge
                      ];
  };

  # ============================================================
  # LOCALE / TIME
  # ============================================================

  time.timeZone = "Asia/Kolkata";
  i18n.defaultLocale = "en_IN";
  i18n.extraLocaleSettings = {
    LC_ADDRESS        = "en_IN";
    LC_IDENTIFICATION = "en_IN";
    LC_MEASUREMENT    = "en_IN";
    LC_MONETARY       = "en_IN";
    LC_NAME           = "en_IN";
    LC_NUMERIC        = "en_IN";
    LC_PAPER          = "en_IN";
    LC_TELEPHONE      = "en_IN";
    LC_TIME           = "en_IN";
  };



  # ============================================================
  # HARDWARE / GPU
  # ============================================================

  zramSwap.enable = true;
  powerManagement.cpuFreqGovernor = "performance";

  hardware.graphics = {
    enable = true;
    extraPackages = with pkgs; [
      intel-ocl
      intel-media-driver   # iHD driver (Broadwell+)
    ];
  };

  # Jellyfin hardware transcoding: iHD driver + grant access to the render node.
  systemd.services.jellyfin = {
    environment.LIBVA_DRIVER_NAME = "iHD";
    # Give the jellyfin service user access to /dev/dri/renderD128.
    serviceConfig.SupplementaryGroups = [ "render" "video" ];
  };

  environment.sessionVariables.LIBVA_DRIVER_NAME = "iHD";

  # ============================================================
  # SERVICES
  # ============================================================

  nixpkgs.config.allowUnfree = true;

  services.glances.enable = true;

  services.dnsproxy = {
    enable = false;
    flags = [ "--cache" "--cache-optimistic" ];
    settings = {
      bootstrap = [ "194.242.2.4:53" "[2a07:e340::4]:53" ];
      upstream = [ "https://base.dns.mullvad.net/dns-query" ];
      listen-addrs = [ "127.0.0.1" "::1" ];
      listen-ports = [ 53 ];
    };
  };

  services.authelia.instances.main = {
    enable = false;
    # The fix: Provide paths to the files you just created
    secrets = {
      jwtSecretFile = "/var/lib/authelia/jwt_secret";
      storageEncryptionKeyFile = "/var/lib/authelia/storage_encryption_key";
    };
    settings = {
      theme = "dark";
      # ... other settings like authentication_backend and storage ...
      storage.local.path = "/var/lib/authelia/db.sqlite3";
    };
  };

  services.caddy = {
    enable = true;
    environmentFile = config.sops.templates."caddy_env".path;
    package = pkgs.caddy.withPlugins {
      plugins = [ "github.com/caddy-dns/cloudflare@v0.2.4" ];
      hash = "sha256-PWadA5qr/gR2qDcT8l8u1Xku7LM2HIfWTLOkzezCYy0=";
    };
    globalConfig = ''
      email {$CADDY_EMAIL}
    '';
    virtualHosts."*.home.algebo.com".extraConfig = ''
      tls {
        dns cloudflare {$CADDY_CLOUDFLARE_TOKEN}
        resolvers 1.1.1.1
      }
      abort
    '';
    virtualHosts."watch.home.algebo.com".extraConfig = ''
      reverse_proxy localhost:8096
    '';
    virtualHosts."hassist.home.algebo.com".extraConfig = ''
      reverse_proxy localhost:8123
    '';
    virtualHosts."homenix.home.algebo.com".extraConfig = ''
      reverse_proxy localhost:61208
    '';
    virtualHosts."pdf.home.algebo.com".extraConfig = ''
      reverse_proxy localhost:8081
    '';
    virtualHosts."z2m.home.algebo.com".extraConfig = ''
      reverse_proxy localhost:8082
    '';
    virtualHosts."netbootxyz.home.algebo.com".extraConfig = ''
      reverse_proxy localhost:3000
    '';
    virtualHosts."aiostreams.home.algebo.com".extraConfig = ''
      reverse_proxy localhost:3002
    '';
    virtualHosts."homebridge.home.algebo.com".extraConfig = ''
      reverse_proxy localhost:8581
    '';
  };

  services.stirling-pdf = { 
    enable = true;
    environment = {
      INSTALL_BOOK_AND_ADVANCED_HTML_OPS = "true";
      SERVER_PORT = 8081;
    };
  };
  systemd.services.stirling-pdf.serviceConfig.TimeoutStopSec = 10;

  services.home-assistant = {
    enable = false;
    extraComponents = [
      # Components required to complete the onboarding
      "analytics"
      "shopping_list"
      # Recommended for fast zlib compression
      # https://www.home-assistant.io/integrations/isal
      "isal"
      "ffmpeg" 
      "homekit"
      "mqtt"
    ];
    customComponents = [
      pkgs.home-assistant-custom-components.xiaomi_miot
    ];
    config = {
      # Includes dependencies for a basic setup
      # https://www.home-assistant.io/integrations/default_config/
      default_config = {};
      http = {
        use_x_forwarded_for = true;
        trusted_proxies = [ "127.0.0.1" "::1" ];
      };
    };
  };

  services.mosquitto = {
    enable = true;
    listeners = [{
      port = 1883;
      address = "0.0.0.0";
      settings.allow_anonymous = false;
      users = {
        z2m = {
          acl = [ "readwrite #" ];
          passwordFile = config.sops.secrets.mosquitto_z2m.path;
        };
        homeassistant = {
          acl = [ "readwrite #" ];
          passwordFile = config.sops.secrets.mosquitto_ha.path;
        };
        dongle_max = {
          acl = [ "readwrite #" ];
          passwordFile = config.sops.secrets.mosquitto_dongle.path;
        };
        homebridge = {
          acl = [ "readwrite #" ];
          passwordFile = config.sops.secrets.mosquitto_homebridge.path;
        };
      };
    }];
  };


  services.zigbee2mqtt = {
    enable = true;
    settings = {
      homeassistant.enabled = config.services.home-assistant.enable;
      permit_join = true;
      advanced = {
        last_seen = "ISO_8601_local";
      };
      availability = {
        enable = true;
      };
      mqtt = {
        server = "mqtt://localhost:1883";
        user = "z2m";
      };
      serial = {
        port = "tcp://192.168.10.110:6638";
        baudrate = 115200;
        adapter = "ember";
        rtscts = false;
      };
      frontend = {
        enabled = true;
        port = 8082;
      };
    };
  };
  systemd.services.zigbee2mqtt.environment = {
  };
  systemd.services.zigbee2mqtt.serviceConfig.EnvironmentFile = [ config.sops.templates."z2m_env".path ];

  services.qbittorrent = {
    enable = false;
    torrentingPort = 35983;
    group = "media";
    serverConfig = {
      LegalNotice.Accepted = true;
      BitTorrent = {
        Session = {
          DefaultSavePath = "/mnt/ssd/my_media/arr_stack/torrents";
          AddTorrentStopped = false;
          AnonymousModeEnabled = true;
          DisableAutoTMMByDefault = false;
          GlobalMaxRatio = 1;
          Interface = "enp2s0";
          InterfaceName = "enp2s0";
          QueueingSystemEnabled = true;
          RequestQueueSize = 5000;
        };
      };
      Preferences = {
        WebUI = {
          Username = "pjain01";
          AlternativeUIEnabled = true;
          RootFolder = "${pkgs.vuetorrent}/share/vuetorrent";
          LocalHostAuth = false;
        };
      };
    };
  };

  services.jellyfin = {
    enable = true;
    group = "media";
  };

  services.prowlarr.enable = false;

  services.tailscale = {
    enable = true;
    useRoutingFeatures = "both";
  };
  
  systemd.services.tailscaled.serviceConfig.Environment = [ 
    "TS_DEBUG_FIREWALL_MODE=nftables" 
  ];

  services.networkd-dispatcher = {
    enable = true;
    rules."50-tailscale-optimizations" = {
      onState = [ "routable" ];
      script = ''
        ${pkgs.ethtool}/bin/ethtool -K enp2s0 rx-udp-gro-forwarding on rx-gro-list off
      '';
    };
  };

  services.clamav = {
    daemon.enable = true;
    updater.enable = true;
  };

  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
    autoPrune = {
      enable = true;
      flags = [ "--all" ];
    };
    defaultNetwork.settings.dns_enabled = true;
  };

  virtualisation.oci-containers = {
    backend = "podman";
    containers = {
      netbootxyz = {
        image = "ghcr.io/netbootxyz/netbootxyz";
        autoStart = true;

        ports = [
          "3000:3000"   # Web UI
          "69:69/udp"   # TFTP
          "8083:80"     # HTTP assets
        ];
        volumes = [
          "/var/lib/netbootxyz/config:/config:idmap"
          "/mnt/ssd/assets:/assets:idmap"
        ];
        environment = {
          TZ = "Asia/Kolkata";
        };
      };

      aiostreams = {
        image = "ghcr.io/viren070/aiostreams:latest";
        ports = [
          "3002:3000"
        ];
        labels = {
          "io.containers.autoupdate" = "registry";
        };
        volumes = [
          "/mnt/ssd/containers/aiostreams/data:/app/data:Z,idmap"
        ];
        environmentFiles = [
          "/mnt/ssd/containers/aiostreams/.env"
        ];
        autoStart = true;
      };

      homebridge = {
        image = "homebridge/homebridge:latest";
        autoStart = true;
       # labels = {
       #   "io.containers.autoupdate" = "registry";
       # };
        extraOptions = [
          "--network=host" # Essential for mDNS / HomeKit device discovery
          "--log-opt=max-size=10mb"
          "--log-opt=max-file=1"
          "--cap-add=NET_RAW"
        ];
        volumes = [
          "/mnt/ssd/containers/homebridge:/homebridge"
        ];
        log-driver = "json-file";
      };

     # gluetun = {
      #  image = "qmcgaw/gluetun:latest";
      #  autoStart = false;

     #   environment = {
     #     VPN_SERVICE_PROVIDER = "custom";
     #     VPN_TYPE = "wireguard";
     #     # WIREGUARD_PRIVATE_KEY is removed
     #     WIREGUARD_ADDRESSES = "10.2.0.2/32, 2a07:b944::2:2/128";
     #     WIREGUARD_PUBLIC_KEY = "S4sou/kWKF1tDtb98ik1PJs5DIOXONZrL0E9lI5lWEI=";
     #     WIREGUARD_ENDPOINT_IP = "149.34.244.174";
     #     WIREGUARD_ENDPOINT_PORT = "51820";
     #     DNS_UPSTREAM_RESOLVER_TYPE = "doh";
     #     DNS_UPSTREAM_IPV6 = "on";
     #     BLOCK_SURVEILLANCE = "on";
     #     BLOCK_ADS = "on";
     #     HTTPPROXY = "on";
     #     SHADOWSOCKS = "on";
     #     HEALTH_VPN_DURATION_INITIAL = "30s";
     #   };

#        ports = [
 #         "8888:8888/tcp"
  #        "8388:8388/tcp"
   #       "8388:8388/udp"
    #    ];

     #   extraOptions = [
      #    "--cap-add=NET_RAW"
      #    "--cap-add=NET_ADMIN"
      #    "--device=/dev/net/tun:/dev/net/tun"
      #  ];
     # };
    };
  };

  systemd.timers."podman-auto-update" = {
    wantedBy = [ "timers.target" ];
  };

  security = {
    protectKernelImage = true;
    sudo.wheelNeedsPassword = false;
  };

  nix = {
    gc = {
      automatic = true;
      dates = "daily";
      options = "--delete-older-than 7d";
    };
  
    settings = {
      auto-optimise-store = false;
      experimental-features = [ "nix-command" "flakes" ];
      download-buffer-size = 524288000;
    };
    optimise.automatic = true;
    optimise.dates = [ "weekly" ];
  };

  # Btrfs regular health checks
  services.btrfs.autoScrub = {
    enable = true;
    interval = "monthly";
    fileSystems = [ "/" "/mnt/ssd" ];
  };

  system.autoUpgrade = {
    channel = "https://channels.nixos.org/nixos-26.05";
    enable = true;
    allowReboot = true;
    dates = "weekly";
  };

  users.users = {
    pjain01 = {
      isNormalUser = true;
      description = "Pranshu Jain";
      extraGroups = [ "wheel" "render" "video" "media" "containers" ];
      packages = with pkgs; [];
    };
    containers = {
      isSystemUser = true;
      group = "containers";
      uid = 2000;
    };
  };
  
  users.groups = { 
    media = {};
    containers.gid = 2000;
  };

  programs.tmux = {
    enable = true;
    clock24 = true;
    shortcut = "a"; # Changes prefix to Ctrl-a
  };

  programs.git = {
    enable = true;
    config = {
      user = {
        name = "pjhckr";
        email = "pjhckr@users.noreply.github.com";
      };
      init = {
        defaultBranch = "main";
      };
      core = {
        sshCommand = "ssh -i /root/.ssh/id_ed25519 -o IdentitiesOnly=yes";
      };
    };
  };

  environment.systemPackages = with pkgs; [
    wget
    jellyfin
    jellyfin-web
    jellyfin-ffmpeg
    dig
    sops
    ssh-to-age
    htop
    curl
    unzip
    ghostty
  ];
  
  system.stateVersion = "26.05";

}
