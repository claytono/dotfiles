{
  description = "My personal Nix packages";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    codex.url = "github:openai/codex?ref=rust-v0.174.0";

    memex = {
      url = "github:nicosuave/memex?ref=v0.34.1";
      flake = false;
    };

    keenable = {
      url = "github:keenableai/keenable-cli?ref=v0.12.0";
      flake = false;
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Include the nix-search-cli flake
    nix-search-cli = {
      url = "github:peterldowns/nix-search-cli";
    };

    # Include strace-macos
    strace-macos = {
      url = "github:Mic92/strace-macos";
    };
  };

  outputs = { self, nixpkgs, codex, memex, keenable, home-manager, nix-search-cli, strace-macos }:
    let
      pkgsFor = system: nixpkgs.legacyPackages.${system};
      codexSource = codex.outPath;
      codexVersion =
        (builtins.fromTOML (builtins.readFile (codexSource + "/codex-rs/Cargo.toml")))
        .workspace.package.version;
      codexReleasePackages = {
        aarch64-darwin = {
          target = "aarch64-apple-darwin";
          hash = "sha256-YGE/T5LTGf/DBluMB7sTOQaerse44pBQxprtH1kiTvU=";
        };
        aarch64-linux = {
          target = "aarch64-unknown-linux-musl";
          hash = "sha256-nxuzEqlYF4rD4IocrbOanxp+qo20neaRCOU8RQCl6Qo=";
        };
        x86_64-linux = {
          target = "x86_64-unknown-linux-musl";
          hash = "sha256-w1TQhxRSFUnxt/aN4AwezqsWcu9iH0IegDugVqelEBM=";
        };
      };
      memexSource = memex;
      memexVersion =
        (builtins.fromTOML (builtins.readFile (memexSource + "/Cargo.toml")))
        .package.version;
      memexReleasePackages = {
        aarch64-darwin = {
          asset = "macos-arm64";
          hash = "sha256-+RbpXN/Jv1fMS01kqxOh92CadKe4yOSlFEGX0tidaK8=";
        };
      };
      keenableVersion =
        (builtins.fromTOML (builtins.readFile (keenable + "/Cargo.toml")))
        .package.version;
      keenableReleasePackages = {
        aarch64-darwin = {
          target = "aarch64-apple-darwin";
          hash = "sha256-jg556/D50Hn+G7WRpfotflnEVEE3a2/6NSmlmPPSDsk=";
        };
        aarch64-linux = {
          target = "aarch64-unknown-linux-musl";
          hash = "sha256-8I+NzsoKE5wHaGy691c5JBxw0z7c1joiJuDRlBcEKmw=";
        };
        x86_64-linux = {
          target = "x86_64-unknown-linux-musl";
          hash = "sha256-qxhYfp/kvUdyWEmJ9+P/Vx7ozf3HgRp3zp4f+n9goEY=";
        };
      };
      supportedSystems = builtins.attrNames codexReleasePackages;
      memexSystems = builtins.attrNames memexReleasePackages;
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
      codexFixedOutputs = map (system:
        let release = codexReleasePackages.${system};
        in {
          input = "codex";
          file = "flake.nix";
          attrPath = [ "codexReleasePackages" system "hash" ];
          url = "https://github.com/openai/codex/releases/download/rust-v${codexVersion}/codex-package-${release.target}.tar.gz";
          hashType = "sha256";
        }) supportedSystems;
      memexFixedOutputs = map (system:
        let release = memexReleasePackages.${system};
        in {
          input = "memex";
          file = "flake.nix";
          attrPath = [ "memexReleasePackages" system "hash" ];
          url = "https://github.com/nicosuave/memex/releases/download/v${memexVersion}/memex-${memexVersion}-${release.asset}.tar.gz";
          hashType = "sha256";
        }) memexSystems;
      keenableFixedOutputs = map (system:
        let release = keenableReleasePackages.${system};
        in {
          input = "keenable";
          file = "flake.nix";
          attrPath = [ "keenableReleasePackages" system "hash" ];
          url = "https://github.com/keenableai/keenable-cli/releases/download/v${keenableVersion}/keenable-cli-${release.target}.tar.gz";
          hashType = "sha256";
        }) supportedSystems;
      refreshableFixedOutputs = codexFixedOutputs ++ memexFixedOutputs ++ keenableFixedOutputs;
      codexPackage = {
        fetchurl,
        lib,
        installShellFiles,
        stdenvNoCC,
        versionCheckHook,
        installShellCompletions ? stdenvNoCC.buildPlatform.canExecute stdenvNoCC.hostPlatform,
        ...
      }:
        let release = codexReleasePackages.${stdenvNoCC.hostPlatform.system};
        in stdenvNoCC.mkDerivation (finalAttrs: {
          pname = "codex";
          version = codexVersion;

          src = fetchurl {
            url = "https://github.com/openai/codex/releases/download/rust-v${finalAttrs.version}/codex-package-${release.target}.tar.gz";
            hash = release.hash;
          };
          sourceRoot = ".";

          nativeBuildInputs = [
            installShellFiles
          ];

          dontConfigure = true;
          dontBuild = true;

          installPhase = ''
            runHook preInstall

            mkdir -p $out
            cp -R . $out/

            runHook postInstall
          '';

          postInstall = lib.optionalString installShellCompletions ''
            installShellCompletion --cmd codex \
              --bash <($out/bin/codex completion bash) \
              --fish <($out/bin/codex completion fish) \
              --zsh <($out/bin/codex completion zsh)
          '';

          doInstallCheck = true;
          nativeInstallCheckInputs = [ versionCheckHook ];

          meta = {
            description = "Lightweight coding agent that runs in your terminal";
            homepage = "https://github.com/openai/codex";
            changelog = "https://raw.githubusercontent.com/openai/codex/refs/tags/rust-v${finalAttrs.version}/CHANGELOG.md";
            license = lib.licenses.asl20;
            mainProgram = "codex";
            platforms = lib.platforms.unix;
          };
        });
      codexPkgFor = system: (pkgsFor system).callPackage codexPackage {
      };
      memexPackage = {
        fetchurl,
        lib,
        stdenvNoCC,
        versionCheckHook,
        ...
      }:
        let release = memexReleasePackages.${stdenvNoCC.hostPlatform.system};
        in stdenvNoCC.mkDerivation (finalAttrs: {
          pname = "memex";
          version = memexVersion;

          src = fetchurl {
            url = "https://github.com/nicosuave/memex/releases/download/v${finalAttrs.version}/memex-${finalAttrs.version}-${release.asset}.tar.gz";
            hash = release.hash;
          };
          sourceRoot = ".";

          dontConfigure = true;
          dontBuild = true;

          installPhase = ''
            runHook preInstall

            install -Dm755 memex $out/bin/memex

            runHook postInstall
          '';

          doInstallCheck = true;
          nativeInstallCheckInputs = [ versionCheckHook ];

          meta = {
            description = "Fast local history search for local agent logs";
            homepage = "https://github.com/nicosuave/memex";
            license = lib.licenses.mit;
            mainProgram = "memex";
            platforms = memexSystems;
          };
        });
      memexPkgFor = system: (pkgsFor system).callPackage memexPackage {
      };
      keenablePackage = {
        fetchurl,
        installShellFiles,
        lib,
        stdenvNoCC,
        versionCheckHook,
        installShellCompletions ? stdenvNoCC.buildPlatform.canExecute stdenvNoCC.hostPlatform,
        ...
      }:
        let release = keenableReleasePackages.${stdenvNoCC.hostPlatform.system};
        in stdenvNoCC.mkDerivation (finalAttrs: {
          pname = "keenable-cli";
          version = keenableVersion;

          src = fetchurl {
            url = "https://github.com/keenableai/keenable-cli/releases/download/v${finalAttrs.version}/keenable-cli-${release.target}.tar.gz";
            hash = release.hash;
          };

          nativeBuildInputs = [
            installShellFiles
          ];

          dontConfigure = true;
          dontBuild = true;

          installPhase = ''
            runHook preInstall

            install -Dm755 keenable $out/bin/keenable
            installManPage man/man1/*.1

            runHook postInstall
          '';

          postInstall = lib.optionalString installShellCompletions ''
            installShellCompletion --cmd keenable \
              --bash <($out/bin/keenable completion bash) \
              --fish <($out/bin/keenable completion fish) \
              --zsh <($out/bin/keenable completion zsh)
          '';

          doInstallCheck = true;
          nativeInstallCheckInputs = [ versionCheckHook ];

          meta = {
            description = "Keenable web search and page fetch for AI agents";
            homepage = "https://github.com/keenableai/keenable-cli";
            changelog = "https://github.com/keenableai/keenable-cli/blob/v${finalAttrs.version}/CHANGELOG.md";
            license = lib.licenses.mit;
            mainProgram = "keenable";
            platforms = supportedSystems;
          };
        });
      keenablePkgFor = system: (pkgsFor system).callPackage keenablePackage {
      };
      homeConfigurationFor = system:
        home-manager.lib.homeManagerConfiguration {
          pkgs = pkgsFor system;
          modules = [
            (memexSource + "/nix/hm-module.nix")
            ./home.nix
          ];
          extraSpecialArgs = {
            inherit memexSource nix-search-cli strace-macos;
            codexPkg = codexPkgFor system;
            keenablePkg = keenablePkgFor system;
            memexPkg = if builtins.hasAttr system memexReleasePackages then memexPkgFor system else null;
          };
        };
      systemHomeConfigurations =
        builtins.listToAttrs (map (system: {
          name = "coneill-${system}";
          value = homeConfigurationFor system;
        }) supportedSystems);
    in {
      lib = {
        inherit codexReleasePackages keenableReleasePackages memexReleasePackages memexSource refreshableFixedOutputs supportedSystems;
      };

      packages = forAllSystems (system:
        {
          codex = codexPkgFor system;
          default = codexPkgFor system;
          keenable = keenablePkgFor system;
        }
        // nixpkgs.lib.optionalAttrs (builtins.hasAttr system memexReleasePackages) {
          memex = memexPkgFor system;
        });

      homeConfigurations = systemHomeConfigurations // {
        coneill = systemHomeConfigurations.coneill-aarch64-darwin;
      };

      devShells = forAllSystems (system:
        let pkgs = pkgsFor system;
        in {
          default = pkgs.mkShell {
            packages = [
              pkgs.pre-commit
              pkgs.shellcheck
              (pkgs.python313.withPackages (ps: [ ps.pyyaml ]))
            ];
          };
        }
      );
    };
}
