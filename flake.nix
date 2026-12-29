{
  description = "My personal Nix packages";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    codex.url = "github:openai/codex?ref=rust-v0.180.0";

    memex = {
      url = "github:nicosuave/memex?ref=v0.39.0";
      flake = false;
    };

    keenable = {
      url = "github:keenableai/keenable-cli?ref=v0.13.1";
      flake = false;
    };

    himalaya = {
      url = "github:pimalaya/himalaya?ref=v3.0.0";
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

  outputs = { self, nixpkgs, codex, memex, keenable, himalaya, home-manager, nix-search-cli, strace-macos }:
    let
      pkgsFor = system: nixpkgs.legacyPackages.${system};
      codexSource = codex.outPath;
      codexVersion =
        (builtins.fromTOML (builtins.readFile (codexSource + "/codex-rs/Cargo.toml")))
        .workspace.package.version;
      codexReleasePackages = {
        aarch64-darwin = {
          target = "aarch64-apple-darwin";
          hash = "sha256-X5f30Awi3ngjv9LaVWGg92xER0m3sJF/1v+qM4MZNLE=";
        };
        aarch64-linux = {
          target = "aarch64-unknown-linux-musl";
          hash = "sha256-u5b7aYlOAEcjPLEWojHLFASMSCRd06eMxBM5JeXFgNg=";
        };
        x86_64-linux = {
          target = "x86_64-unknown-linux-musl";
          hash = "sha256-LLi8w5KrfVoY52e71zUPvYjUma2iXWunuq8z3BC3DLI=";
        };
      };
      memexSource = memex;
      memexVersion =
        (builtins.fromTOML (builtins.readFile (memexSource + "/Cargo.toml")))
        .package.version;
      memexReleasePackages = {
        aarch64-darwin = {
          asset = "macos-arm64";
          hash = "sha256-n7LqlFSDAlAGNrMurRnpEPZ0vHCCYFMbPxJabaCppUY=";
        };
      };
      keenableVersion =
        (builtins.fromTOML (builtins.readFile (keenable + "/Cargo.toml")))
        .package.version;
      keenableReleasePackages = {
        aarch64-darwin = {
          target = "aarch64-apple-darwin";
          hash = "sha256-GyteodQtXYfgdjJPHJB1M3Ux/5egimx5FAVb8wbLlQU=";
        };
        aarch64-linux = {
          target = "aarch64-unknown-linux-musl";
          hash = "sha256-rsUD+0MwKocYYnueonlMuB++ucDcNsEtX/0ZcoAIj4c=";
        };
        x86_64-linux = {
          target = "x86_64-unknown-linux-musl";
          hash = "sha256-ZTvXZF1swaMuje26W/bqyya2sUsQv9HTEDBHeHAunNc=";
        };
      };
      himalayaVersion =
        (builtins.fromTOML (builtins.readFile (himalaya + "/Cargo.toml")))
        .package.version;
      himalayaReleasePackages = {
        aarch64-darwin = {
          hash = "sha256-lmjoJMfVGM4NtPAaEKovao1sYxsDpK0gxKuljxnYXMs=";
        };
      };
      supportedSystems = builtins.attrNames codexReleasePackages;
      memexSystems = builtins.attrNames memexReleasePackages;
      himalayaSystems = builtins.attrNames himalayaReleasePackages;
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
      himalayaFixedOutputs = map (system: {
        input = "himalaya";
        file = "flake.nix";
        attrPath = [ "himalayaReleasePackages" system "hash" ];
        url = "https://github.com/pimalaya/himalaya/releases/download/v${himalayaVersion}/himalaya.${system}.tgz";
        hashType = "sha256";
      }) himalayaSystems;
      refreshableFixedOutputs = codexFixedOutputs ++ memexFixedOutputs ++ keenableFixedOutputs ++ himalayaFixedOutputs;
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
      himalayaPackage = {
        fetchurl,
        installShellFiles,
        lib,
        stdenvNoCC,
        versionCheckHook,
        ...
      }:
        let
          inherit (stdenvNoCC.hostPlatform) system;
          release = himalayaReleasePackages.${system};
        in stdenvNoCC.mkDerivation (finalAttrs: {
          pname = "himalaya";
          version = himalayaVersion;

          src = fetchurl {
            url = "https://github.com/pimalaya/himalaya/releases/download/v${finalAttrs.version}/himalaya.${system}.tgz";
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

            install -Dm755 himalaya $out/bin/himalaya
            installManPage share/man/*
            installShellCompletion --cmd himalaya \
              --bash share/completions/himalaya.bash \
              --fish share/completions/himalaya.fish \
              --zsh share/completions/_himalaya

            runHook postInstall
          '';

          doInstallCheck = true;
          nativeInstallCheckInputs = [ versionCheckHook ];

          meta = {
            description = "CLI to manage emails";
            homepage = "https://github.com/pimalaya/himalaya";
            changelog = "https://github.com/pimalaya/himalaya/releases/tag/v${finalAttrs.version}";
            license = with lib.licenses; [ asl20 mit ];
            mainProgram = "himalaya";
            platforms = himalayaSystems;
          };
        });
      himalayaPkgFor = system: (pkgsFor system).callPackage himalayaPackage {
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
            himalayaPkg = if builtins.hasAttr system himalayaReleasePackages then himalayaPkgFor system else null;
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
        inherit codexReleasePackages himalayaReleasePackages keenableReleasePackages memexReleasePackages memexSource refreshableFixedOutputs supportedSystems;
      };

      packages = forAllSystems (system:
        {
          codex = codexPkgFor system;
          default = codexPkgFor system;
          keenable = keenablePkgFor system;
        }
        // nixpkgs.lib.optionalAttrs (builtins.hasAttr system memexReleasePackages) {
          memex = memexPkgFor system;
        }
        // nixpkgs.lib.optionalAttrs (builtins.hasAttr system himalayaReleasePackages) {
          himalaya = himalayaPkgFor system;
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
