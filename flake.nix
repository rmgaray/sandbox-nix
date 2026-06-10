{
  description = "Cloudflare sandbox - Linux seccomp made easy";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
    sandbox-src = {
      url = "github:cloudflare/sandbox";
      flake = false;
    };
  };

  outputs = { self, nixpkgs, flake-utils, sandbox-src }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = nixpkgs.legacyPackages.${system};
        
        # Build libseccomp with static library
        libseccomp-static = pkgs.libseccomp.overrideAttrs (oldAttrs: {
          dontDisableStatic = true;
          configureFlags = (oldAttrs.configureFlags or []) ++ [
            "--enable-static"
          ];
          outputs = [ "out" "dev" "lib" ];
        });

        sandbox = pkgs.stdenv.mkDerivation {
          pname = "sandbox";
          version = "1.0.0";
          
          src = sandbox-src;
          
          nativeBuildInputs = [ pkgs.gcc ];
          buildInputs = [ libseccomp-static ];
          
          # Set up build environment
          preBuild = ''
            # Create a libseccomp directory structure that the Makefile expects
            mkdir -p libseccomp/include libseccomp/src/.libs
            
            # Copy libseccomp headers
            cp -r ${libseccomp-static.dev}/include/seccomp* libseccomp/include/
            
            # Copy static library - try both lib output and main output
            if [ -f "${libseccomp-static.lib}/lib/libseccomp.a" ]; then
              cp ${libseccomp-static.lib}/lib/libseccomp.a libseccomp/src/.libs/
            elif [ -f "${libseccomp-static}/lib/libseccomp.a" ]; then
              cp ${libseccomp-static}/lib/libseccomp.a libseccomp/src/.libs/
            else
              echo "Error: Cannot find libseccomp.a"
              find ${libseccomp-static} ${libseccomp-static.lib} -name "*.a" || true
              exit 1
            fi
          '';
          
          # Build only libsandbox.so
          buildPhase = ''
            runHook preBuild
            
            echo "Building sandbox.o..."
            $CC -c -fPIC -Ilibseccomp/include -o sandbox.o sandbox.c
            
            echo "Building preload.o..."
            $CC -c -fPIC -Ilibseccomp/include -o preload.o preload.c
            
            echo "Building libsandbox.so..."
            $CC -shared -Wl,--version-script=libsandbox.version -o libsandbox.so \
              sandbox.o preload.o libseccomp/src/.libs/libseccomp.a
            
            runHook postBuild
          '';
          
          installPhase = ''
            runHook preInstall
            
            mkdir -p $out/lib
            cp libsandbox.so $out/lib/
            
            # Create a helper script for easy usage
            mkdir -p $out/bin
            cat > $out/bin/sandbox-env <<'EOFSCRIPT'
#!/usr/bin/env bash
# Helper script to run programs with libsandbox.so preloaded
# Usage: sandbox-env program [args...]
# Set SECCOMP_SYSCALL_ALLOW or SECCOMP_SYSCALL_DENY environment variables before calling
export LD_PRELOAD="$out/lib/libsandbox.so''${LD_PRELOAD:+:$LD_PRELOAD}"
exec "$@"
EOFSCRIPT
            # Replace the $out placeholder with actual path
            sed -i "s|\$out|$out|g" $out/bin/sandbox-env
            chmod +x $out/bin/sandbox-env
            
            runHook postInstall
          '';
          
          meta = with pkgs.lib; {
            description = "Linux seccomp made easy - simple way to enable seccomp filtering";
            homepage = "https://github.com/cloudflare/sandbox";
            license = licenses.mit;
            platforms = platforms.linux;
            maintainers = [ ];
          };
        };
        
      in {
        packages = {
          default = sandbox;
          sandbox = sandbox;
        };
        
        # Development shell with sandbox library available
        devShells.default = pkgs.mkShell {
          buildInputs = [ sandbox ];
          
          shellHook = ''
            echo "Cloudflare sandbox library available!"
            echo ""
            echo "Usage examples from the README:"
            echo ""
            echo "1. Basic usage with LD_PRELOAD:"
            echo "   LD_PRELOAD=${sandbox}/lib/libsandbox.so SECCOMP_SYSCALL_ALLOW=\"fstat:write:exit_group\" ./your-program"
            echo ""
            echo "2. Using the helper script:"
            echo "   sandbox-env SECCOMP_SYSCALL_ALLOW=\"fstat:write:exit_group\" ./your-program"
            echo ""
            echo "3. Deny specific syscalls instead:"
            echo "   LD_PRELOAD=${sandbox}/lib/libsandbox.so SECCOMP_SYSCALL_DENY=\"execve:mprotect\" ./your-program"
            echo ""
            echo "4. Log mode (permissive, for discovering required syscalls):"
            echo "   LD_PRELOAD=${sandbox}/lib/libsandbox.so SECCOMP_SYSCALL_ALLOW=\"\" SECCOMP_DEFAULT_ACTION=log ./your-program"
            echo ""
            echo "Library location: ${sandbox}/lib/libsandbox.so"
            echo "Helper script: sandbox-env"
          '';
        };
      }
    );
}
