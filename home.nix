{ config, pkgs, lib, codexPkg, himalayaPkg, keenablePkg, memexPkg, memexSource, ... }:

let
  username = "coneill";
  homeDirectory = if pkgs.stdenv.hostPlatform.isDarwin then "/Users/${username}" else "/home/${username}";
  memexPollInterval = 300;
  memexCacheDirectory = "${homeDirectory}/.fastembed_cache";

  # FastEmbed otherwise resolves .fastembed_cache relative to the caller's
  # working directory, and an inherited HF_HOME takes precedence during model
  # downloads. Set both cache variables so every Memex invocation uses the
  # model already cached under the home directory.
  memexWithSharedCache = (pkgs.writeShellScriptBin "memex" ''
    export FASTEMBED_CACHE_DIR="${memexCacheDirectory}"
    export HF_HOME="${memexCacheDirectory}"
    exec ${memexPkg}/bin/memex "$@"
  '').overrideAttrs (_: {
    inherit (memexPkg) pname version;
  });

  launchdPath = packages:
    lib.concatStringsSep ":" (
      lib.optionals (packages != [ ]) [ (lib.makeBinPath packages) ]
      ++ [ "/usr/bin" "/bin" "/usr/sbin" "/sbin" ]
    );

  launchdEnvironment = { packages ? [ ], extra ? { } }:
    {
      HOME = homeDirectory;
      SHELL = "${pkgs.bash}/bin/bash";
      PATH = launchdPath packages;
    } // extra;

  # Custom package to include only the watch binary from procps on macOS
  watch-only = pkgs.stdenv.mkDerivation {
    name = "watch-only";
    unpackPhase = "true";
    buildPhase = "true";
    installPhase = ''
      mkdir -p $out/bin
      cp ${pkgs.procps}/bin/watch $out/bin/
    '';
    meta = with pkgs.lib; {
      description = "Only the watch binary from procps for macOS";
      platforms = platforms.darwin;
    };
  };

  # Custom package to include only specific binaries from coreutils and findutils
  coreutils-partial = pkgs.stdenv.mkDerivation {
    name = "coreutils-partial";
    unpackPhase = "true";
    buildPhase = "true";
    installPhase = ''
      mkdir -p $out/bin
      cp ${pkgs.coreutils}/bin/timeout $out/bin/
      cp ${pkgs.findutils}/bin/find $out/bin/
    '';
    meta = with pkgs.lib; {
      description = "Only timeout from coreutils and find from findutils";
      platforms = platforms.darwin;
    };
  };

  # Custom package to include only the ts binary from moreutils
  ts-only = pkgs.stdenv.mkDerivation {
    name = "ts-only";
    unpackPhase = "true";
    buildPhase = "true";
    installPhase = ''
      mkdir -p $out/bin
      cp ${pkgs.moreutils}/bin/ts $out/bin/
    '';
    meta = with pkgs.lib; {
      description = "Only the ts binary from moreutils";
      platforms = platforms.darwin;
    };
  };

  dagu =
    pkgs.stdenv.mkDerivation rec {
      pname = "dagu";
      version = "2.3.8";
      src = pkgs.fetchurl {
        url = "https://github.com/dagu-org/dagu/releases/download/v${version}/dagu_${version}_darwin_arm64.tar.gz";
        hash = "sha256-FKZ4H2/QhVgFEqKHKWjJ2mBLvubdZrqLul6Gp5sz4bM=";
      };
      sourceRoot = ".";
      installPhase = ''
        mkdir -p $out/bin
        cp dagu $out/bin/
        chmod +x $out/bin/dagu
      '';
      meta = with pkgs.lib; {
        description = "A powerful, lightweight workflow engine for scheduling and running complex pipelines";
        homepage = "https://github.com/dagu-org/dagu";
        platforms = [ "aarch64-darwin" ];
      };
    };

  node-exporter-wrapper = pkgs.writeShellScript "node-exporter-wrapper" ''
    set -u

    while true; do
      tailscale_ip=$(tailscale ip -4 2>/dev/null | sed -n '1p')
      if [ -n "$tailscale_ip" ]; then
        exec ${pkgs.prometheus-node-exporter}/bin/node_exporter \
          --web.listen-address=127.0.0.1:9100 \
          --web.listen-address="$tailscale_ip:9100"
      fi

      echo "node-exporter: waiting for Tailscale IPv4 address" >&2
      sleep 10
    done
  '';

in {
  imports = [ ./config/herdr/herdr.nix ];

  home.username = username;
  home.homeDirectory = homeDirectory;
  home.stateVersion = "24.05";

  programs.home-manager.enable = true;

  programs.memex = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    package = memexWithSharedCache;
    settings = {
      # Embed with EmbeddingGemma 2 on hajnal's mlx-serve over Tailscale,
      # instead of on the Mac CPU.
      embeddings = "remote";
      model = "embeddinggemma-2-8bit";
      embedding_base_url = "http://hajnal.cow-banjo.ts.net:11234/v1";
      # mlx-serve needs no key. Without this, memex falls back to
      # OPENAI_API_KEY and refuses to send it over plain http. Nothing sets
      # this variable.
      embedding_api_key_env = "MEMEX_EMBEDDING_NO_KEY";
      # memex sends 64 inputs per request by default. hajnal works on one
      # request at a time, so a batch that big makes every other client
      # wait behind it.
      embedding_batch_size = 8;
      auto_index_on_search = false;
      index_service_mode = "continuous";
      index_service_poll_interval = memexPollInterval;
      index_service_plist = "${config.home.homeDirectory}/Library/LaunchAgents/com.memex.index.plist";

      # Keep credentials out of the local index, not just out of what leaves
      # the Mac. The built-in rules miss how secrets reach transcripts here:
      # API keys in URLs, lowercase YAML/JSON fields, kubeconfigs, cookies,
      # curl -u and op item edit. Changing these patterns reparses and
      # re-embeds the whole index, as does a memex release that changes the
      # built-in rules.
      redaction = {
        enabled = true;
        egress = true;
        patterns = [
          # Keys in URL query strings (cross-seed and *arr ?apikey=,
          # X-Plex-Token), when the value mixes letters and digits.
          ''[?&](?i:apikey|api_key|api-key|x-plex-token|access_token|auth_token|token|auth|key|password|pass)=(?<secret>[A-Za-z0-9_\-.~%]*[0-9][A-Za-z0-9_\-.~%]*[A-Za-z][A-Za-z0-9_\-.~%]*|[A-Za-z0-9_\-.~%]*[A-Za-z][A-Za-z0-9_\-.~%]*[0-9][A-Za-z0-9_\-.~%]*)''
          # `name: value`, `name=value` or "name": "value" where the name
          # ends in a credential word (client_secret, db_password,
          # unifi_api_key, rawcookie) and the value mixes letters and
          # digits, which skips Secret key names, CONSTANTS and paths.
          ''(?i:[a-z0-9_.\-]*(?:password|passwd|passphrase|secret|token|apikey|api[_\-]key|secret[_\-]key|(?:private|encryption|access|auth|master|signing|admin)[_\-]?key|psk|cookie))\\?["']?[ \t]*(?::|=|=>)[ \t]*\\?["']?(?<secret>[^\s"'`\\,;{}\[\]<>()|&$]*[0-9][^\s"'`\\,;{}\[\]<>()|&$]*[A-Za-z][^\s"'`\\,;{}\[\]<>()|&$]*|[^\s"'`\\,;{}\[\]<>()|&$]*[A-Za-z][^\s"'`\\,;{}\[\]<>()|&$]*[0-9][^\s"'`\\,;{}\[\]<>()|&$]*)''
          # Kubeconfig client private keys.
          ''client-key-data:[ \t]*(?<secret>[A-Za-z0-9+/=]{16,})''
          # curl/wget -u user:password, also -uuser:password and
          # --user=user:password. The password may contain @; a $VAR or
          # {template} reference is left alone.
          ''(?:^|[\s'"=])(?:-u[ \t]*|--user[ \t=]+)["']?[^\s:"'\-][^\s:"']*:(?<secret>[^\s"'$\{][^\s"']{2,})''
          # Notion integration tokens.
          ''(?<secret>(?:ntn|secret)_[A-Za-z0-9]{40,})''
          # 1Password field assignments: 'API Token[password]=...'.
          ''\[(?:password|concealed)\]=(?<secret>[^\s"'\\]+)''
          # First cookie in Set-Cookie and Cookie headers.
          ''(?i:set-cookie|cookie)["']?[ \t]*:[ \t]*["']?[^=;\s"']+=(?<secret>[^;\s"'\\]{8,})''
          # Further session-like cookies in a Cookie header.
          '';[ \t]*[A-Za-z0-9_.\-]*(?i:sess|sid|auth|token|csrf|login|remember)[A-Za-z0-9_.\-]*=(?<secret>[^;\s"'\\]*[0-9][^;\s"'\\]*[A-Za-z][^;\s"'\\]*|[^;\s"'\\]*[A-Za-z][^;\s"'\\]*[0-9][^;\s"'\\]*)''
          # Token and key headers beyond X-API-Key: X-Plex-Token,
          # X-API-Token, X-Auth-Key.
          ''(?i:x-[a-z\-]*(?:token|key|auth)|api-token)["']?[ \t]*:[ \t]*["']?(?<secret>[A-Za-z0-9._~+/=\-]{8,})''
          # The same credential names with a double- or single-quoted
          # value, where punctuation such as $ ; ( | belongs to the
          # value. Still needs letters and digits, and a value starting
          # with $ or { is a variable or template reference.
          ''(?i:[a-z0-9_.\-]*(?:password|passwd|passphrase|secret|token|apikey|api[_\-]key|secret[_\-]key|(?:private|encryption|access|auth|master|signing|admin)[_\-]?key|psk|cookie))\\?["']?[ \t]*(?::|=|=>)[ \t]*\\?"(?<secret>[0-9][^"\\\s]*[A-Za-z][^"\\\s]*|[A-Za-z][^"\\\s]*[0-9][^"\\\s]*|[^"\\\s$\{0-9A-Za-z][^"\\\s]*(?:[0-9][^"\\\s]*[A-Za-z]|[A-Za-z][^"\\\s]*[0-9])[^"\\\s]*)''
          ''(?i:[a-z0-9_.\-]*(?:password|passwd|passphrase|secret|token|apikey|api[_\-]key|secret[_\-]key|(?:private|encryption|access|auth|master|signing|admin)[_\-]?key|psk|cookie))\\?["']?[ \t]*(?::|=|=>)[ \t]*\\?'(?<secret>[0-9][^'\\\s]*[A-Za-z][^'\\\s]*|[A-Za-z][^'\\\s]*[0-9][^'\\\s]*|[^'\\\s$\{0-9A-Za-z][^'\\\s]*(?:[0-9][^'\\\s]*[A-Za-z]|[A-Za-z][^'\\\s]*[0-9])[^'\\\s]*)''
        ];
        sensitive_files = [
          "secrets.yaml"
          "secrets.yml"
          "*.kubeconfig"
        ];
      };
    };
  };

  programs.git = {
    enable = true;

    signing = {
      key = "clayton@oneill.net";
      signByDefault = pkgs.stdenv.hostPlatform.isDarwin;
      format = "openpgp";
    };

    settings = {
      user = {
        name = "Clayton O'Neill";
        email = "clayton@oneill.net";
      };
      alias = {
        lg = "log --oneline --graph --all --decorate --abbrev-commit";
      };
      color = {
        diff = "auto";
        status = "auto";
        branch = "auto";
        ui = "auto";
      };
      core.excludesfile = "~/.gitignore";
      branch.autosetuprebase = "always";
      log = {
        decorate = true;
        mailmap = true;
      };
      github.user = "claytono";
      protocol.version = 2;
      push = {
        default = "current";
        autoSetupRemote = true;
      };
      init.defaultBranch = "main";
      pull.rebase = true;
      "url \"git@github.com:\"".pushInsteadOf = "https://github.com/";
    } // lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
      credential.helper = "osxkeychain";
    };
  };

  xdg.configFile."home-manager".source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/dotfiles";
  xdg.configFile."zellij/config.kdl".source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/dotfiles/.config/zellij/config.kdl";
  xdg.configFile."zellij/layouts/main.kdl".source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/dotfiles/.config/zellij/layouts/main.kdl";
  # macOS only: the config launches /Users/coneill/.nix-profile/bin/bash
  xdg.configFile."ghostty/config" = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/dotfiles/.config/ghostty/config";
  };

  # macOS only: the API token is in the login Keychain, read when himalaya runs
  xdg.configFile."himalaya/config.toml" = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    text = ''
      [accounts.fastmail]
      default = true
      jmap.server = "https://api.fastmail.com/jmap/session"
      jmap.auth.bearer.token.command = ["/usr/bin/security", "find-generic-password", "-s", "fastmail-himalaya", "-a", "api-token", "-w"]
    '';
  };

  home.file.".bash_profile".source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/dotfiles/.bash_profile";
  home.file.".bashrc".source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/dotfiles/.bashrc";
  home.file.".agents/skills/memex-search" = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    source = memexSource + "/skills/memex-search";
    force = true;
  };
  home.file.".claude/skills/memex-search" = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    source = memexSource + "/skills/memex-search";
    force = true;
  };
  home.file.".memex/config.toml" = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    force = true;
  };
  home.file.".codex/skills/renovate-eval" = {
    source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/github-actions/renovate-eval";
  };
  home.file.".tmux.conf".source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/dotfiles/.tmux.conf";
  home.file."bin/ssh-known-hosts-update".source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/dotfiles/scripts/ssh-known-hosts-update";
  home.file."bin/cco-claude" = {
    source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/dotfiles/scripts/cco-wrapper";
    force = true;
  };
  home.file."bin/cco-codex" = {
    source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/dotfiles/scripts/cco-wrapper";
    force = true;
  };
  home.file."bin/cco-opencode" = {
    source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/dotfiles/scripts/cco-wrapper";
    force = true;
  };
  home.file."bin/cco-claude-safe" = {
    source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/dotfiles/scripts/cco-claude-safe";
    force = true;
  };
  home.file."bin/gh-pr-create-fill".source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/dotfiles/scripts/gh-pr-create-fill";
  xdg.configFile."direnv/lib/op-secrets.sh".source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/dotfiles/config/direnv/lib/op-secrets.sh";
  home.file."bin/op-secrets-status".source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/dotfiles/scripts/op-secrets-status";
  home.file."bin/op-secrets-refresh".source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/dotfiles/scripts/op-secrets-refresh";
  home.file."bin/op-secret".source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/src/dotfiles/scripts/op-secret";

  home.packages = with pkgs; [
    argocd
    atool
    atuin
    bash
    bash-completion
    bun
    dust
    cachix
    codeowners
    codexPkg
    curl
    direnv
    diskus
    fd
    ffmpeg
    fzf
    gh
    git-crypt
    kubernetes-helm
    htop
    jq
    k9s
    keenablePkg
    ketch
    kubecolor
    kubectx
    kubectl
    lftp
    lsd
    mtr
    nix-search-cli
    nmap
    nodejs_24
    p7zip
    patchutils_0_4_2
    pre-commit
    prettyping
    prometheus-node-exporter
    python3
    pstree
    pv
    rclone
    restic
    ripgrep
    socat
    timer
    tmux
    todoist-cli
    uv
    vim
    wget
    xz
    yadm
    yq-go
    yt-dlp
    zellij
  ] ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
    watch-only
    coreutils-partial
    ts-only
    dagu
    himalayaPkg
  ];

  launchd.agents.dagu = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${config.home.homeDirectory}/src/dotfiles/config/dagu/dagu-wrapper.sh"
      ];
      EnvironmentVariables = launchdEnvironment {
        packages = [
          dagu
          pkgs.coreutils
        ];
        extra = {
          DAGU_AUTH_MODE = "none";
        };
      };
      KeepAlive = true;
      RunAtLoad = true;
      StandardOutPath = "${config.home.homeDirectory}/.local/share/dagu/dagu.stdout.log";
      StandardErrorPath = "${config.home.homeDirectory}/.local/share/dagu/dagu.stderr.log";
    };
  };

  launchd.agents."node-exporter" = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "${node-exporter-wrapper}"
      ];
      EnvironmentVariables = launchdEnvironment {
        packages = [
          pkgs.coreutils
          pkgs.gnused
          pkgs.tailscale
        ];
      };
      KeepAlive = true;
      RunAtLoad = true;
      StandardOutPath = "${config.home.homeDirectory}/.local/share/prometheus-exporters/node-exporter.stdout.log";
      StandardErrorPath = "${config.home.homeDirectory}/.local/share/prometheus-exporters/node-exporter.stderr.log";
    };
  };

  launchd.agents.memex = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      Label = "com.memex.index";
      ProgramArguments = [
        "${memexWithSharedCache}/bin/memex"
        "index"
        "--watch"
        "--watch-interval"
        (toString memexPollInterval)
      ];
      EnvironmentVariables = launchdEnvironment { };
      KeepAlive = true;
      RunAtLoad = true;
      # Continuous embedding work must yield CPU and disk bandwidth to
      # interactive applications; ProcessType alone only applies launchd's
      # general background resource policy.
      ProcessType = "Background";
      Nice = 10;
      LowPriorityIO = true;
      WorkingDirectory = config.home.homeDirectory;
      StandardOutPath = "${config.home.homeDirectory}/.memex/index-service.log";
      StandardErrorPath = "${config.home.homeDirectory}/.memex/index-service.err.log";
    };
  };

  home.activation.daguDataDir = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin (lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    mkdir -p "${config.home.homeDirectory}/.local/share/dagu"
  '');

  home.activation.prometheusExportersDataDir = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin (lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    mkdir -p "${config.home.homeDirectory}/.local/share/prometheus-exporters"
  '');
}
