{
        description = "Crypt of the NecroDancer Synchrony modding: API docs and mods";

        inputs = {
                nixpkgs.url = "nixpkgs/nixos-26.05";

                dev-tools = {
                        url = "git+https://github.com/Ivan-Johnson/DevTools.git?ref=refs/heads/mainline";
                        inputs.nixpkgs.follows = "nixpkgs";
                };

                cotn-docs-official = {
                        url = "git+ssh://git@github.com/Ivan-Johnson/CotN-docs.git?ref=mainline";
                        flake = false;
                };

                cotn-docs-game-data = {
                        url = "git+ssh://git@github.com/Ivan-Johnson/CotN-docs.git?ref=game-data";
                        flake = false;
                };
        };

        outputs =
                {
                        self,
                        nixpkgs,
                        dev-tools,
                        cotn-docs-official,
                        cotn-docs-game-data,
                }:
                let
                        system = "x86_64-linux";
                        pkgs = import nixpkgs { inherit system; };

                        mods = import ./Mods/flake-module.nix {
                                inherit pkgs;
                                official = cotn-docs-official;
                                gameData = cotn-docs-game-data;
                        };

                        docDownloader = import ./DocDownloader/flake-module.nix {
                                inherit pkgs;
                                official = cotn-docs-official;
                        };

                        # An array of all the different `flake-module.nix`s
                        modules = [
                                docDownloader
                                (import ./AuthoredDocs/flake-module.nix {
                                        inherit pkgs;
                                        official = cotn-docs-official;
                                        gameData = cotn-docs-game-data;
                                        inherit (docDownloader) converted;
                                })
                                mods
                                (import ./GameData/flake-module.nix {
                                        inherit pkgs;
                                        inherit (mods) liveGame;
                                })
                        ];

                        disjointUnion = pkgs.lib.foldl' pkgs.lib.attrsets.unionOfDisjoint { };

                        # Every flake input `follows` this flake's nixpkgs, so pin
                        # bumps go through flake.lock rather than per-input nixpkgs
                        # versions. A lock node is a nixpkgs if its name starts with
                        # `nixpkgs` (Nix names a second one `nixpkgs_2`) or it points
                        # at the nixpkgs repo under another name.
                        lockNodes = (builtins.fromJSON (builtins.readFile ./flake.lock)).nodes;
                        isNixpkgs =
                                name:
                                let
                                        original = lockNodes.${name}.original or { };
                                in
                                builtins.match "nixpkgs.*" name != null
                                || (original.id or null) == "nixpkgs"
                                || (original.repo or null) == "nixpkgs";
                        lockedNixpkgs = builtins.filter isNixpkgs (builtins.attrNames lockNodes);
                        nixpkgsCount = toString (builtins.length lockedNixpkgs);
                        singleNixpkgs = pkgs.runCommand "cotn-single-nixpkgs" { } ''
                                if [ ${nixpkgsCount} -ne 1 ]; then
                                        echo "flake.lock holds ${nixpkgsCount} nixpkgs (${toString lockedNixpkgs}); give each input with a nixpkgs input \`inputs.nixpkgs.follows = \"nixpkgs\"\`" >&2
                                        exit 1
                                fi
                                touch "$out"
                        '';

                        # Flatten the modules
                        #
                        # e.g. `modules[*].packages` -> `merged.packages`
                        merged = {
                                packages = disjointUnion (map (m: m.packages or { }) modules);
                                checks = disjointUnion (map (m: m.checks or { }) modules);
                                apps = disjointUnion (map (m: m.apps or { }) modules);

                                # Unlike the other merged.*, which are attribute
                                # sets, `devShellList` is a list.
                                devShellList = map (m: m.devShell) modules;
                        };
                in
                {
                        devShells.${system}.default = pkgs.mkShell {
                                inputsFrom = [ dev-tools.devShells.${system}.default ] ++ merged.devShellList;
                                shellHook = ''
                                        export ITJ_GIT_PREPUSH_ENABLE_NIX_CHECKS=
                                '';
                        };

                        # What `nix fmt`, and thus `build-format`, runs.
                        formatter.${system} = dev-tools.formatter.${system};

                        # `checks.package` builds every package, so
                        # `build-release` skips its own `nix build`.
                        lib.itjBuildRelease.checksCoverBuild = true;

                        packages.${system} = disjointUnion [
                                # The default is to build a linkfarm of all modules
                                { default = pkgs.linkFarm "cotn-modding" merged.packages; }

                                # Alternatively you can build just one module; e.g. `nix build .#docs`
                                merged.packages
                        ];

                        checks.${system} = disjointUnion [
                                merged.checks
                                {
                                        single-nixpkgs = singleNixpkgs;
                                        package = self.packages.${system}.default;
                                }
                        ];

                        apps.${system} = merged.apps;
                };
}
