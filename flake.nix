{
  description = "dictyonos - Asterinas framekernel + sixos/s6 userland + Lix, bootable under QEMU";

  # Everything here is expensive to build and content-addressed, so a cache pays
  # for itself on the second machine. The key is the public half; the cache is
  # written by CI (.github/workflows/ci.yml) with a repository secret.
  #
  # Nix honours a flake's nixConfig only when flake configuration is trusted,
  # i.e. with --accept-flake-config or accept-flake-config = true in nix.conf.
  # Without that it warns and builds from source, as before.
  nixConfig = {
    extra-substituters = [ "https://dictyonos.cachix.org" ];
    extra-trusted-public-keys = [
      "dictyonos.cachix.org-1:IRpGeZZJpVtQ7uPSCYKHbhz012v62JVyFwFH5ZSbSh8="
    ];
  };

  inputs = {
    # The Asterinas framekernel, pinned to the revision this glue layer was
    # developed and verified against.
    asterinas.url = "github:asterinas/asterinas/2912c53908ad0e910fa7659f3b4ba1cc6b1a2d0e";

    # sixos and infuse.nix are plain source trees: neither ships a flake.nix.
    sixos = {
      url = "git+https://codeberg.org/amjoseph/sixos?rev=26c564b4b4c1957259b065636e71f4ef87da0295";
      flake = false;
    };
    infuse = {
      url = "git+https://codeberg.org/amjoseph/infuse.nix?rev=fb79a7663a229c41400256359882261fc23f001a";
      flake = false;
    };

    # sixos s6-rc patch series (sixos/pkgs/patches/s6-rc) only applies to the
    # 24.05 s6-rc, so this revision is load-bearing.
    nixpkgs-sixos = {
      url = "github:NixOS/nixpkgs/nixos-24.05";
      flake = false;
    };

    # Lix is taken prebuilt from a newer nixpkgs; 24.05 predates
    # lixPackageSets and compiling Lix from source is expensive.
    #
    # This is a release branch rather than nixos-unstable on purpose: the
    # unstable revision at the time of writing ships a Lix whose meson options
    # no longer match its build script (ERROR: Unknown option: mimalloc), and
    # release branches are guaranteed to be fully substituted. 26.05 is also the
    # channel the Asterinas NixOS distro targets.
    nixpkgs-lix = {
      url = "github:NixOS/nixpkgs/nixos-26.05";
      flake = false;
    };

    # tvl's yants type system, which sixos imports. sixos' own default fetches
    # it from code.tvl.fyi (now a Cloudflare 403), and there is no standalone
    # tvl-fyi/yants flake: the pinned file lives inside tvl-fyi/depot at
    # nix/yants/default.nix at this revision (its sha256 matches the fallback
    # fetchurl hash in default.nix). flake = false: only the tree is needed.
    yants = {
      url = "github:tvl-fyi/depot/aa122cbae78ce97d60c0c98ba14df753d97e40b1";
      flake = false;
    };
  };

  outputs =
    {
      self,
      asterinas,
      sixos,
      infuse,
      nixpkgs-sixos,
      nixpkgs-lix,
      yants,
    }:
    let
      system = "x86_64-linux";
      lib = import (nixpkgs-sixos + "/lib");

      # nixpkgs 26.05 supplies the newer Lix and also Limine 12 + mtools +
      # dosfstools + util-linux that boot-image.nix needs; 24.05's Limine is
      # too old for the config/install procedure used here.
      lixPkgs = import nixpkgs-lix { inherit system; };

      # Run the kernel build in the packageset Asterinas itself pins, with its
      # own overlay applied: that is what supplies the matching Rust nightly and
      # the prebuilt Linux vDSOs the kernel embeds.
      pkgsKernel = import asterinas.inputs.nixpkgs.outPath {
        inherit system;
        overlays = [ asterinas.overlays.default ];
      };

      vendor = import ./vendor.nix {
        pkgs = pkgsKernel;
        inherit asterinas;
        rustToolchain = pkgsKernel.asterinas-rust-toolchain;
      };

      kernel = import ./kernel.nix {
        pkgs = pkgsKernel;
        inherit lib asterinas;
        inherit (vendor) cargoConfig vendor;
      };

      mkDictyonos = profile: import ./default.nix {
        inherit system;
        nixpkgs-src = nixpkgs-sixos;
        inherit lixPkgs;
        sixos-src = sixos;
        infuse-src = infuse;
        # Locked yants source file from the tvl-fyi/depot input above.
        yants-src = yants + "/nix/yants/default.nix";
        inherit profile;
        # kernelElf is deliberately NOT passed: embedding the kernel in the
        # system image would make <configuration>/boot/kernel a reference to the
        # payload, and Nix's reference scanner follows the store paths its debug
        # info mentions -- which drags the entire Rust toolchain into the image
        # closure (4.3 GiB instead of 0.9 GiB). QEMU gets the kernel through
        # -kernel anyway, so the image keeps the place-holder.
      };

      # The standard system is what default/rootfs/system point at; the other
      # profiles are derived from the same composition code, not copies.
      dictyonos = mkDictyonos "rootfs";
      dictyonosMinimal = mkDictyonos "minimal";
      dictyonosDev = mkDictyonos "dev";

      mkRootfs = profile: d: import ./rootfs.nix {
        pkgs = d.pkgs;
        inherit profile;
        inherit (d) configuration closureInfo;
      };

      rootfs = mkRootfs "rootfs" dictyonos;
      rootfsMinimal = mkRootfs "minimal" dictyonosMinimal;
      rootfsDev = mkRootfs "dev" dictyonosDev;

      # Self-bootable disk image: MBR + FAT32 boot partition with Limine and a
      # multiboot2 copy of the kernel/initrd, plus the standard rootfs as the
      # ext2 second partition (root=/dev/vda2). It reuses the artifacts above;
      # only the kernel copy inside the image is patched (boot-image.nix).
      bootImage = import ./boot-image.nix {
        pkgs = lixPkgs;
        inherit kernel rootfs;
        initramfs = dictyonos.initramfs;
        configuration = dictyonos.configuration;
      };

      # One-shot launcher: bakes every artifact path in and defers to the
      # script, which still accepts the DICTYONOS_* overrides. qemu, e2fsprogs
      # and openssh are put on PATH because the launcher runs the machine, makes
      # the state disk and generates the throwaway ssh keypair -- a host that has
      # nothing but Nix installed can run this flake as-is. (export
      # QEMU_BIN=/usr/bin/qemu-system-x86_64 to use the host's qemu instead.)
      runVm = dictyonos.pkgs.writeShellScriptBin "dictyonos-run-vm" ''
        export PATH="${dictyonos.pkgs.qemu}/bin:${dictyonos.pkgs.e2fsprogs}/bin:${dictyonos.pkgs.openssh}/bin:$PATH"
        export DICTYONOS_KERNEL_ELF=${kernel}/asterinas-osdk-bin.elf
        export DICTYONOS_INITRAMFS=${dictyonos.initramfs}/initrd
        export DICTYONOS_ROOTFS=${rootfs}
        export DICTYONOS_CONFIG=${dictyonos.configuration}
        exec ${./scripts/run-vm.sh} "$@"
      '';

      # Same launcher, in image mode: QEMU gets no -kernel/-initrd/-append and
      # boots the disk image through SeaBIOS and Limine instead.
      runImageVm = dictyonos.pkgs.writeShellScriptBin "dictyonos-run-vm-image" ''
        export PATH="${dictyonos.pkgs.qemu}/bin:${dictyonos.pkgs.e2fsprogs}/bin:${dictyonos.pkgs.openssh}/bin:$PATH"
        export DICTYONOS_BOOT_IMAGE=${bootImage}/dictyonos-bootable.img
        exec ${./scripts/run-vm.sh} "$@"
      '';
    in
    {
      packages.${system} = {
        # nix build / nix run without an attribute.
        default = rootfs;

        inherit rootfs kernel;
        inherit bootImage;
        rootfs-minimal = rootfsMinimal;
        rootfs-dev = rootfsDev;
        inherit (dictyonos) initramfs;

        # The sixos top-level configuration derivation (what ownerboot/kexec
        # would normally have handed to the kernel).
        system = dictyonos.configuration;
        system-minimal = dictyonosMinimal.configuration;
        system-dev = dictyonosDev.configuration;
      };

      apps.${system} = {
        default = {
          type = "app";
          program = "${runVm}/bin/dictyonos-run-vm";
        };

        # Boot the self-bootable disk image instead of handing the kernel to
        # QEMU directly: `AUTO=1 nix run .#boot-image`.
        boot-image = {
          type = "app";
          program = "${runImageVm}/bin/dictyonos-run-vm-image";
        };
      };

      devShells.${system} = {
        # The Asterinas toolchain, for hacking on the kernel itself.
        default = asterinas.devShells.${system}.default;
        kernel = asterinas.devShells.${system}.default;
      };

      formatter.${system} = dictyonos.pkgs.nixfmt-rfc-style;
    };
}
