{
  # Reproducible toolchain for the benchmarks.
  #
  #   nix develop               # shell with julia, python3+sympy, git
  #   nix run .#bench           # run every bench (run_all.jl)
  #   nix develop .#site        # shell with hugo, go and python3 for tools/site/build.sh
  #
  # When this repository is the `benchmark` submodule of the paper repository,
  # the same commands work with ./benchmark in place of `.`.
  #
  # nixpkgs is pinned by flake.lock. Julia is the official 1.13.4 binary
  # tarball (nixpkgs only ships 1.12 at the pinned revision), patched for the
  # Nix store the same way nixpkgs' julia-bin is. Python is the nixpkgs
  # interpreter with sympy; PythonCall is pointed at it so that CondaPkg does
  # not resolve anything at run time. Giac, PARI and the C++ wrapper come from
  # the Julia artifacts pinned in the environments' Manifest.toml files.
  description = "Computer algebra system benchmarks (Giac.jl, Symbolics.jl, SymPy, SymJ.jl, Primes.jl, LibPARI.jl)";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; };
      juliaVersion = "1.13.4";
      julia = pkgs.stdenv.mkDerivation {
        pname = "julia-bin";
        version = juliaVersion;
        src = pkgs.fetchurl {
          url = "https://julialang-s3.julialang.org/bin/linux/x64/1.13/julia-${juliaVersion}-linux-x86_64.tar.gz";
          hash = "sha256-zxZY8TuR+szNV9QUZNcSWg5IodJPSQYtcVMtBNTsQTA=";
        };
        nativeBuildInputs = [ pkgs.autoPatchelfHook ];
        buildInputs = [ pkgs.stdenv.cc.cc.lib ];
        autoPatchelfIgnoreMissingDeps = true;
        dontStrip = true;
        installPhase = ''
          mkdir -p $out
          cp -r . $out
        '';
      };
      # mathilda (https://github.com/stblake/mathilda, Apache-2.0), a Mathematica-like kernel in C99: the self-contained
      # Linux build of a weekly release, pinned by its hash (issue 16). It bundles its libraries (GMP, MPFR, FLINT,
      # ECM, LAPACK, SuiteSparse...); autoPatchelf only points it at the Nix loader and libc.
      mathildaVersion = "0.7029";
      mathilda = pkgs.stdenv.mkDerivation {
        pname = "mathilda";
        version = mathildaVersion;
        src = pkgs.fetchurl {
          url = "https://github.com/stblake/mathilda/releases/download/v${mathildaVersion}/mathilda-linux-x86_64.tar.gz";
          hash = "sha256-U3GkXHHXqwxpH/9jPiICByTvac/jDgzYUtplHf3m8G4=";
        };
        nativeBuildInputs = [ pkgs.autoPatchelfHook ];
        buildInputs = [ pkgs.stdenv.cc.cc.lib ];
        autoPatchelfIgnoreMissingDeps = true;
        dontStrip = true;
        installPhase = ''
          mkdir -p $out
          cp -r . $out
          addAutoPatchelfSearchPath $out/lib
        '';
      };
      # Ferratica (https://github.com/townhill/Ferratica, PolyForm-Noncommercial-1.0.0), a computer algebra system in Go
      # built around the Risch algorithm: the Linux build of a release, pinned by its hash. The binary is statically
      # linked, so it is installed as it is.
      ferraticaVersion = "0.1.1";
      ferratica = pkgs.stdenv.mkDerivation {
        pname = "ferratica";
        version = ferraticaVersion;
        src = pkgs.fetchurl {
          url = "https://github.com/townhill/Ferratica/releases/download/v${ferraticaVersion}/ferratica_linux_amd64.tar.gz";
          hash = "sha256-/QeWy/x4LS/H2WJS0QAjovDQzRuIMqZx8JAF82WSE2k=";
        };
        dontStrip = true;
        dontPatchELF = true;
        installPhase = ''
          install -Dm755 ferratica $out/bin/ferratica
          install -Dm644 LICENSE $out/share/licenses/ferratica/LICENSE
        '';
      };
      # Published Linux x86-64 Python wheel, GPL-3.0-only. The hash fixes both
      # the engine and its Python interface for the benchmark environment.
      grobx = pkgs.python3Packages.buildPythonPackage {
        pname = "grobx";
        version = "0.202.1";
        format = "wheel";
        src = pkgs.fetchurl {
          url = "https://files.pythonhosted.org/packages/46/98/66778a83a7ea569465c9f5647cede7a8cc9e892c8a8ea2f9eed7b20ceca1/grobx-0.202.1-cp312-abi3-manylinux_2_28_x86_64.whl";
          hash = "sha256-sx8Wyq8h+GCdHE7sZ665cRmDTyCJVBEhCU+ScH3TWU8=";
        };
        nativeBuildInputs = [ pkgs.autoPatchelfHook ];
        pythonImportsCheck = [ "grobx" ];
        meta.license = pkgs.lib.licenses.gpl3Only;
      };
      python = pkgs.python3.withPackages (p: [ p.sympy p.numpy grobx ]);
      # the CortexJS Compute Engine (MathJSON, JavaScript), pinned by the npm tarball; driven by Node.js
      computeEngine = pkgs.fetchzip {
        url = "https://registry.npmjs.org/@cortex-js/compute-engine/-/compute-engine-0.210.1.tgz";
        hash = "sha256-6HA2FGZXp/jTPjCTQAneCSfqmOkR8Rw4h7lZOQwVhRc=";
      };
      # Sage 10.10 and Maxima 5.50 are not yet in nixpkgs. Their conda-forge
      # builds and transitive dependencies are fixed by envs/sage/pixi.lock.
      # The FHS environment lets conda binaries run on NixOS without changing
      # the host. Sage's Giac and FriCAS backends still use the Nix binaries.
      sageFhs = pkgs.buildFHSEnv {
        name = "casbench-pixi";
        targetPkgs = p: [ p.pixi p.bash p.coreutils ];
        runScript = "pixi";
      };
      sageBackends = pkgs.lib.makeBinPath [ pkgs.giac pkgs.fricas ];
      sage = pkgs.writeShellScriptBin "sage" ''
        d="''${BENCH_DIR:-$PWD}"
        manifest="$d/envs/sage/pixi.toml"
        if [ "''${1:-}" = -python ]; then
          shift
          export CASBENCH_SAGE_BACKENDS=${sageBackends}
          exec ${sageFhs}/bin/casbench-pixi run --locked --manifest-path "$manifest" \
            bash -c 'export PATH="$CASBENCH_SAGE_BACKENDS:$PATH"; exec python "$@"' -- "$@"
        fi
        exec ${sageFhs}/bin/casbench-pixi run --locked --manifest-path "$manifest" sage "$@"
      '';
      maxima = pkgs.writeShellScriptBin "maxima" ''
        d="''${BENCH_DIR:-$PWD}"
        if [ "''${1:-}" = --version ]; then
          output=$(${sageFhs}/bin/casbench-pixi run --locked --manifest-path "$d/envs/sage/pixi.toml" maxima --version)
          while IFS= read -r line; do
            case "$line" in "Maxima "*) printf '%s\n' "$line"; exit 0 ;; esac
          done <<< "$output"
          echo "Maxima version not found" >&2
          exit 1
        fi
        exec ${sageFhs}/bin/casbench-pixi run --locked --manifest-path "$d/envs/sage/pixi.toml" maxima "$@"
      '';
      runtimeInputs = [ julia python pkgs.git pkgs.util-linux pkgs.coreutils maxima pkgs.fricas sage pkgs.giac pkgs.macaulay2 pkgs.nodejs_26 mathilda ferratica ];
      envHook = ''
        export JULIA_PYTHONCALL_EXE=${python}/bin/python3
        export JULIA_CONDAPKG_BACKEND=Null
        export JULIA_NUM_THREADS=1
        export OPENBLAS_NUM_THREADS=1
        export JULIA_PKG_PRECOMPILE_AUTO=1
        export COMPUTE_ENGINE_DIR=${computeEngine}
      '';
      bench = pkgs.writeShellApplication {
        name = "bench";
        inherit runtimeInputs;
        text = ''
          ${envHook}
          d="''${BENCH_DIR:-$PWD}"
          [ -f "$d/run_all.jl" ] || d="$PWD/benchmark"
          [ -f "$d/run_all.jl" ] || { echo "run from the repository or benchmark directory, or set BENCH_DIR" >&2; exit 1; }
          cd "$d"
          # Install the locked Sage/Maxima environment before timing starts.
          # Simple benches that do not use either system need no conda setup.
          needsSage=false
          if [ "$#" -eq 0 ]; then needsSage=true; fi
          for bench in "$@"; do
            case "$bench" in A-interfaces|F|G|G-hard|H|J) needsSage=true ;; esac
          done
          if "$needsSage"; then
            ${sageFhs}/bin/casbench-pixi install --locked --manifest-path "$d/envs/sage/pixi.toml"
          fi
          h="''${BENCH_HOST:-$(hostname)}"
          mkdir -p "results/$h"
          {
            echo "# environment capture $(date -u +%Y-%m-%dT%H:%M:%SZ)"
            echo "flake_rev ${self.rev or "dirty"}"
            # the run and the commit of this capture (flake_rev is "dirty" whenever a tracked file differs, results/
            # history.tsv included): one capture per run, matched to its machine blocks by run_id
            echo "run_id ''${BENCH_RUN_ID:-unset}"
            echo "harness_commit $(git rev-parse HEAD 2>/dev/null || echo unknown)"
            echo "nixpkgs_rev ${nixpkgs.rev}"
            sha256sum envs/sage/pixi.lock
            julia --startup-file=no -e 'using InteractiveUtils; versioninfo()'
            lscpu
          } >> "results/$h/environment.txt" 2>&1
          exec nice -n 10 julia --startup-file=no run_all.jl "$@"
        '';
      };
    in {
      packages.${system} = { inherit julia bench grobx; grobx-python = python; default = bench; };
      apps.${system}.bench = { type = "app"; program = "${bench}/bin/bench"; };
      devShells.${system} = {
        default = pkgs.mkShell {
          packages = runtimeInputs;
          shellHook = envHook;
        };
        site = pkgs.mkShell {
          packages = [ pkgs.hugo pkgs.go pkgs.python3 ];
        };
      };
    };
}
