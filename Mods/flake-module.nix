# The Mods context's flake outputs: the mod zips, the offline checks (lint,
# layout, and each test-*.lua / test-*.bash), the live-game-run,
# itj-impure-tests, itj-impure-scope and lua-check apps, the dev shell, whose
# shellHook locates the game's log and mods directory, and the sandbox binds
# that reach them. `liveGame` is the part GameData reuses to run a mod in the
# live game.
{
        pkgs,
        # The game data (`GameData/`) and the raw official docs, which the
        # Lua stubs are generated from.
        gameData,
        official,
}:
let
        mkModZip =
                name: drvName:
                pkgs.runCommand drvName { nativeBuildInputs = [ pkgs.zip ]; } ''
                        mkdir -p "$out"
                        cd ${./.}/${name}
                        # HostOnly/ runs outside the game (ADR 0011).
                        zip -qr "$out/${name}.zip" . -x 'HostOnly/*'
                '';

        helloWorldModZip = mkModZip "HelloWorld" "hello-world-mod-zip";

        # Not shipped to players; a generic test-running framework that
        # HelloWorld (and any other mod under test) optionally requires at
        # load-time to register and run its behavioral tests. See
        # `Mods/TestFramework`. It requires IpcFramework, so the two install
        # together.
        testFrameworkZip = mkModZip "TestFramework" "test-framework-zip";

        # Not shipped to players either; the channels between a mod and a
        # program on the host (ADR 0010).
        ipcFrameworkZip = mkModZip "IpcFramework" "ipc-framework-zip";

        # Stubs of the game's Lua modules, for lua-language-server; see
        # `Mods/LiveGame/lua-stubs.py`.
        luaStubs = pkgs.runCommand "cotn-lua-stubs" { nativeBuildInputs = [ pkgs.python3 ]; } ''
                python3 ${./LiveGame/lua-stubs.py} \
                        ${gameData}/module-apis.json \
                        ${official}/vortexbuffer.com/synchrony/docs/modules \
                        "$out"
        '';

        # Every default lua-language-server diagnostic fails `lua-check`,
        # except these two: `need-check-nil` flags every use of a value an
        # API may return nil for, and `redundant-parameter` every extra
        # argument to a stub that names its parameters. Synchrony injects
        # `event` into every mod.
        luaCheckConfig = pkgs.writeText "lua-check.json" (
                builtins.toJSON {
                        "runtime.version" = "LuaJIT";
                        # From the workspace, `Mods/`: `require "TestFramework.api"`.
                        "runtime.path" = [ "?.lua" ];
                        # In a library, the stubs are not checked themselves.
                        "workspace.library" = [ "${luaStubs}" ];
                        "workspace.checkThirdParty" = false;
                        "diagnostics.globals" = [ "event" ];
                        "diagnostics.disable" = [
                                "need-check-nil"
                                "redundant-parameter"
                        ];
                        "diagnostics.severity" = {
                                "unused-local" = "Error";
                                "redefined-local" = "Error";
                                "lowercase-global" = "Error";
                        };
                }
        );

        # Static analysis of every mod's Lua against the game's API, catching
        # e.g. a misspelled event, module function or enumeration entry
        # without needing the game itself; see `Mods/LiveGame/lua-check.bash`.
        luaCheck = pkgs.writeShellApplication {
                name = "lua-check";
                runtimeInputs = [
                        pkgs.coreutils
                        pkgs.gawk
                        pkgs.git
                        pkgs.gnugrep
                        pkgs.gnused
                        pkgs.jq
                        pkgs.lua-language-server
                ];
                runtimeEnv.LUA_CHECK_CONFIG = luaCheckConfig;
                text = builtins.readFile ./LiveGame/lua-check.bash;
        };

        modsLuaCheck = pkgs.runCommand "cotn-mods-lua-check" { nativeBuildInputs = [ luaCheck ]; } ''
                lua-check ${./.}
                touch "$out"
        '';

        bundleLuajit = pkgs.luajit.withPackages (p: [ p.cjson ]);

        # Validates and rewrites the bundle layout; the one home of the rules
        # `install-mods` relies on. See `Mods/LiveGame/bundle-layout.lua`.
        bundleLayout = pkgs.writeShellApplication {
                name = "bundle-layout";
                runtimeInputs = [
                        pkgs.coreutils
                        pkgs.findutils
                        bundleLuajit
                ];
                text = ''
                        exec luajit ${./LiveGame/bundle-layout.lua} "$@"
                '';
        };

        # The conventions `install-mods` relies on, e.g. that each mod's
        # directory is named after its namespace.
        modsLayout = pkgs.runCommand "cotn-mods-layout" { nativeBuildInputs = [ bundleLayout ]; } ''
                bundle-layout check ${./.}
                touch "$out"
        '';

        # Each claim test file backs the authored page it is named after, so a
        # change to that page runs it
        # (Docs/Adr/0008-claim-tests-run-only-when-their-page-changes.md).
        # Each player page has one, except the pages listed here; the list
        # only shrinks.
        playerPagesWithoutClaimTests = [
                "cadence"
                "minibosses"
                "monkeys"
                "trapchest"
                "wraith"
        ];
        claimTestsLayout = pkgs.runCommand "cotn-claim-tests-layout" { } ''
                status=0
                for path in ${./ClaimTests}/*.lua; do
                        name=''${path##*/}
                        if [ ! -e "${../AuthoredDocs/Src}/''${name%.lua}.md" ]; then
                                echo "Mods/ClaimTests/$name backs no page: AuthoredDocs/Src/''${name%.lua}.md does not exist" >&2
                                status=1
                        fi
                done
                exempt=" ${pkgs.lib.concatStringsSep " " playerPagesWithoutClaimTests} "
                for path in ${../AuthoredDocs/Src}/*.md; do
                        grep -q '^For players\.' "$path" || continue
                        page=''${path##*/}
                        page=''${page%.md}
                        if [ -e "${./ClaimTests}/$page.lua" ]; then
                                if [[ $exempt == *" $page "* ]]; then
                                        echo "AuthoredDocs/Src/$page.md has claim tests now: drop it from playerPagesWithoutClaimTests in Mods/flake-module.nix" >&2
                                        status=1
                                fi
                        elif [[ $exempt != *" $page "* ]]; then
                                echo "AuthoredDocs/Src/$page.md is a player page with no claim tests: add Mods/ClaimTests/$page.lua" >&2
                                status=1
                        fi
                done
                if ((status != 0)); then
                        exit 1
                fi
                touch "$out"
        '';

        # Only the test framework starts a run, seeds it, or changes how levels
        # generate (Docs/Adr/0012-the-test-framework-owns-every-test-run.md),
        # so no test leaves a run's setup behind for the next test, nor plays
        # a run seed other than its levelGen's (Docs/Adr/0016).
        testsOwnNoRuns = pkgs.runCommand "cotn-tests-own-no-runs" { } ''
                shopt -s nullglob
                pattern='GameSession\.(start|restart)\b|(levelGenerate|levelSequenceUpdate)\b|NetRNG\.setSeed|Seeded\b'
                status=0
                for path in ${./.}/ClaimTests/*.lua ${./.}/*/tests.lua ${./.}/*/*-tests.lua; do
                        if grep -nE "$pattern" "$path" >&2; then
                                echo "''${path#${./.}/}: a test starts no run, sets no seed and adds no level generation handler; declare levelGen or call api.newRun (Mods/TestFramework/api.lua)" >&2
                                status=1
                        fi
                done
                if ((status != 0)); then
                        exit 1
                fi
                touch "$out"
        '';

        # Tests the layout rules and the rewrite on fixtures, in-process and
        # through the real `bundle-layout` wrapper; see
        # `Mods/LiveGame/test-bundle-layout.lua`.
        bundleLayoutTest =
                pkgs.runCommand "cotn-bundle-layout-test"
                        {
                                nativeBuildInputs = [
                                        bundleLayout
                                        bundleLuajit
                                        pkgs.coreutils
                                ];
                        }
                        ''
                                cd ${./LiveGame}
                                luajit test-bundle-layout.lua
                                touch "$out"
                        '';

        # Runs the real IpcFramework, both sides, against each other in a fake
        # game; see `Mods/LiveGame/test-ipc.py`.
        ipcTest =
                pkgs.runCommand "cotn-ipc-test"
                        {
                                nativeBuildInputs = [
                                        pkgs.luajit
                                        pkgs.python3
                                ];
                        }
                        ''
                                python3 ${./.}/LiveGame/test-ipc.py
                                touch "$out"
                        '';

        # Runs the bytecode parser behind `ScrapeGameData` under plain
        # LuaJIT; see `Mods/LiveGame/test-bytecode-api.lua`.
        bytecodeApiTest =
                pkgs.runCommand "cotn-bytecode-api-test" { nativeBuildInputs = [ pkgs.luajit ]; }
                        ''
                                cd ${./.}
                                luajit LiveGame/test-bytecode-api.lua
                                touch "$out"
                        '';

        # Runs TestFramework's suite verdicts that no self-test can show,
        # under plain LuaJIT; see `Mods/LiveGame/test-test-framework-api.lua`.
        testFrameworkApiTest =
                pkgs.runCommand "cotn-test-framework-api-test" { nativeBuildInputs = [ pkgs.luajit ]; }
                        ''
                                cd ${./.}
                                luajit LiveGame/test-test-framework-api.lua
                                touch "$out"
                        '';

        # Installs mods from the source tree (not the store, which only
        # sees git-tracked files) into the game as one bundle mod. Internal to
        # `liveGameRun`. See `Mods/LiveGame/install-mods.bash`.
        installMods = pkgs.writeShellApplication {
                name = "install-mods";
                runtimeInputs = [
                        pkgs.coreutils
                        bundleLayout
                        pkgs.git
                        pkgs.jq
                        pkgs.rsync
                ];
                text = builtins.readFile ./LiveGame/install-mods.bash;
        };

        # Steam's game state, relative to $HOME. The prefix path is platform specific,
        # e.g. the native Steam runtime vs Proton.
        steamDir = ".local/share/Steam";
        cotnCompatdata = "${steamDir}/steamapps/compatdata/247080";
        cotnLocalModsDir = "${cotnCompatdata}/pfx/drive_c/users/steamuser/AppData/Local/NecroDancer/mods/";

        # Only correct while CotN runs natively on this machine, under this
        # user, via this specific Proton prefix (id 247080).
        cotnLogPath = "/home/i/.local/share/Steam/steamapps/common/Crypt of the NecroDancer/NecroDancer64/NecroDancer.log";

        # The one module that drives the live game: takes the game-instance
        # lock, installs, forces a reload, and can check the reload and wait
        # for a log line. Impure, so it lives in `apps`. See `Mods/LiveGame/live-game-run.bash` and
        # Docs/Adr/0009-one-module-owns-the-live-game-instance.md.
        liveGameRun = pkgs.writeShellApplication {
                name = "live-game-run";
                runtimeInputs = [
                        pkgs.coreutils
                        pkgs.gawk
                        pkgs.git
                        pkgs.gnugrep
                        pkgs.jq
                        pkgs.util-linux
                        installMods
                ];
                text = builtins.readFile ./LiveGame/live-game-run.bash;
        };

        # Runs the installed tests through TestFramework's channel; see
        # `Mods/TestFramework/HostOnly/test-harness.py`. It runs from the
        # store's copy of Mods/, where it finds the IpcFramework client.
        testHarness = pkgs.writeShellApplication {
                name = "test-harness";
                runtimeInputs = [ pkgs.python3 ];
                text = ''
                        exec python3 ${./.}/TestFramework/HostOnly/test-harness.py "$@"
                '';
        };

        # Notifies the desktop when the game's log goes idle; see
        # `Mods/LiveGame/cotn-log-idle-notify.bash`.
        logIdleNotify = pkgs.writeShellApplication {
                name = "cotn-log-idle-notify";
                runtimeInputs = [
                        pkgs.coreutils
                        pkgs.libnotify
                ];
                text = builtins.readFile ./LiveGame/cotn-log-idle-notify.bash;
        };

        # Tests the lock, the wait, the install options and the history
        # against a fake game log; see `Mods/LiveGame/test-live-game-run.bash`.
        liveGameRunTest =
                pkgs.runCommand "cotn-live-game-run-test"
                        {
                                nativeBuildInputs = [
                                        liveGameRun
                                        pkgs.coreutils
                                        pkgs.gnugrep
                                        pkgs.jq
                                        pkgs.util-linux
                                ];
                        }
                        ''
                                FAKE_GAME=${./LiveGame/test-fake-game.bash} bash ${./LiveGame/test-live-game-run.bash}
                                touch "$out"
                        '';

        # The single unit-test entrypoint: runs each pass through
        # `live-game-run` and judges the results. Impure
        # (needs a running, native Steam/Proton CotN instance and a live mods
        # directory), so it lives in `apps` rather than `checks`: exposed as
        # `nix run .#itj-impure-tests`. See
        # `Mods/LiveGame/itj-impure-tests.bash`.
        impureTests = pkgs.writeShellApplication {
                name = "itj-impure-tests";
                runtimeInputs = [
                        pkgs.coreutils
                        pkgs.git
                        pkgs.gawk
                        pkgs.gnugrep
                        pkgs.util-linux
                        impureScope
                        liveGameRun
                        testHarness
                ];
                text = builtins.readFile ./LiveGame/itj-impure-tests.bash;
        };

        # Tests the entrypoint's verdicts against a fake game log, through the
        # real `live-game-run`, and `test-harness`'s own exits; see
        # `Mods/LiveGame/test-itj-impure-tests.bash`.
        impureTestsTest =
                pkgs.runCommand "cotn-impure-tests-test"
                        {
                                nativeBuildInputs = [
                                        impureTests
                                        testHarness
                                        pkgs.coreutils
                                        pkgs.git
                                        pkgs.gnugrep
                                        pkgs.util-linux
                                ];
                        }
                        ''
                                FAKE_GAME=${./LiveGame/test-fake-game.bash} bash ${./LiveGame/test-itj-impure-tests.bash}
                                touch "$out"
                        '';

        # Tells `build-release` whether a change can affect the live suite;
        # see `Mods/LiveGame/itj-impure-scope.bash`.
        impureScope = pkgs.writeShellApplication {
                name = "itj-impure-scope";
                runtimeInputs = [
                        pkgs.coreutils
                        pkgs.git
                        pkgs.gnugrep
                ];
                text = builtins.readFile ./LiveGame/itj-impure-scope.bash;
        };

        # Feeds the classifier fixture path lists and checks its prefix lists
        # against the repo's tracked files; see
        # `Mods/LiveGame/test-itj-impure-scope.bash`.
        impureScopeTest =
                pkgs.runCommand "cotn-impure-scope-test"
                        {
                                nativeBuildInputs = [
                                        impureScope
                                        pkgs.coreutils
                                ];
                        }
                        ''
                                bash ${./LiveGame/test-itj-impure-scope.bash} ${../.}
                                touch "$out"
                        '';
in
{
        # What other modules need to drive the live game; not merged into the
        # flake's outputs.
        liveGame = { inherit liveGameRun; };

        packages = {
                hello-world-mod = helloWorldModZip;
                test-framework = testFrameworkZip;
                ipc-framework = ipcFrameworkZip;
        };

        checks = {
                mods-lua-check = modsLuaCheck;
                mods-layout = modsLayout;
                claim-tests-layout = claimTestsLayout;
                tests-own-no-runs = testsOwnNoRuns;
                bytecode-api = bytecodeApiTest;
                test-framework-api = testFrameworkApiTest;
                ipc = ipcTest;
                bundle-layout = bundleLayoutTest;
                live-game-run = liveGameRunTest;
                itj-impure-tests = impureTestsTest;
                itj-impure-scope = impureScopeTest;
        };

        apps = {
                live-game-run = {
                        type = "app";
                        program = "${liveGameRun}/bin/live-game-run";
                        meta.description = "Lock the game, install the named mods as one bundle mod and reload: nix run .#live-game-run -- [--until LINE] Foo Bar";
                };

                test-harness = {
                        type = "app";
                        program = "${testHarness}/bin/test-harness";
                        meta.description = "Run the installed tests in the live game, stopping them on SIGTERM: nix run .#test-harness -- run [SELECTOR...]";
                };

                itj-impure-tests = {
                        type = "app";
                        program = "${impureTests}/bin/itj-impure-tests";
                        meta.description = "Rsync mods into the game's local mods directory and run its automated test suite";
                };

                lua-check = {
                        type = "app";
                        program = "${luaCheck}/bin/lua-check";
                        meta.description = "Check every mod's Lua against the game's API with lua-language-server: nix run .#lua-check -- [MODS_DIR]";
                };

                itj-impure-scope = {
                        type = "app";
                        program = "${impureScope}/bin/itj-impure-scope";
                        meta.description = "Print none, all, or the test files that the changed paths on stdin can affect, and warn of statistical tests left out";
                };
        };

        # run-containerized mounts these in order, parents before children, reading
        # them from the flake's upstream commit on the host. The whole Steam dir is
        # copy-on-write, so a sandbox can run its own CotN with the host's cached
        # Steam login without changing it. Over it, the log and the whole Proton
        # prefix are read-only (e.g. for replays), and the mods dir is read-write, so
        # installs reach the host's game.
        #
        # Steam decrypts that login only on the host's machine ID, derived partly from
        # the NICs' MACs: /sys/class/net links into /sys/devices, which holds each
        # NIC's `address`. It also reads /dev/disk/by-id, which can't be bound here:
        # run-containerized mounts a fresh /dev after these binds.
        sandboxBinds = [
                {
                        kind = "cow";
                        path = "~/${steamDir}";
                }
                {
                        kind = "ro";
                        path = cotnLogPath;
                }
                {
                        kind = "ro";
                        path = "~/${cotnCompatdata}";
                }
                {
                        kind = "rw";
                        path = "~/${cotnLocalModsDir}";
                }
                {
                        kind = "ro";
                        path = "/sys/class/net";
                }
                {
                        kind = "ro";
                        path = "/sys/devices";
                }
        ];

        devShell = pkgs.mkShell {
                buildInputs = [
                        impureTests
                        liveGameRun
                        logIdleNotify
                        testHarness

                        # For packaging mods
                        pkgs.zip
                        pkgs.unzip

                        # For checking mod Lua before a live reload
                        luaCheck
                        # For an editor, with lua-check's stubs as its library.
                        pkgs.lua-language-server
                        pkgs.luajit
                ];
                shellHook = ''
                        export COTN_COMPATDATA="$HOME/${cotnCompatdata}"
                        export COTN_LOCAL_MODS_DIR="$HOME/${cotnLocalModsDir}"

                        export COTN_LOG="${cotnLogPath}"

                        # Evidence for when the game stops loading the installed mods;
                        # see live-game-run.bash.
                        export ITJ_BUNDLE_STAMP_ALL=1

                '';
        };
}
