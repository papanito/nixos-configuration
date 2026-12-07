{ config, lib, ... }:
{
  security = {
     protectKernelImage = true;

     # force-enable the Page Table Isolation (PTI) Linux kernel feature
     forcePageTableIsolation = true;
  };

  # Disable unprivileged user namespaces, unless containers are enabled.
  # `security.unprivilegedUsernsClone` only toggled the Debian userns_clone
  # patch and is gone since 26.11; the sysctl is the supported replacement.
  boot = {
    kernel.sysctl = lib.optionalAttrs (!config.virtualisation.containers.enable) {
      "user.max_user_namespaces" = 0;
    } // {
      "fs.suid_dumpable" = 0;
      # prevent pointer leaks
      "kernel.kptr_restrict" = 2;
      # restrict kernel log to CAP_SYSLOG capability
      "kernel.dmesg_restrict" = 1;
      # Note: certian container runtimes or browser sandboxes might rely on the following
      # restrict eBPF to the CAP_BPF capability
      "kernel.unprivileged_bpf_disabled" = 1;
      # should be enabled along with bpf above
      # "net.core.bpf_jit_harden" = 2;
      # restrict loading TTY line disciplines to the CAP_SYS_MODULE
      "dev.tty.ldisk_autoload" = 0;
      # prevent exploit of use-after-free flaws
      "vm.unprivileged_userfaultfd" = 0;
      # kexec is used to boot another kernel during runtime and can be abused
      "kernel.kexec_load_disabled" = 1;
      # Kernel self-protection
      # SysRq exposes a lot of potentially dangerous debugging functionality to unprivileged users
      # 4 makes it so a user can only use the secure attention key. A value of 0 would disable completely
      "kernel.sysrq" = 4;
      # disable unprivileged user namespaces, Note: Docker, NH, and other apps may need this
      # This should be set to 0 if you don't rely on flatpak, NH, Docker, etc.
      # restrict all usage of performance events to the CAP_PERFMON capability
      "kernel.perf_event_paranoid" = 3;
    };

    kernelParams = [
      # make it harder to influence slab cache layout
      "slab_nomerge"
      # enables zeroing of memory during allocation and free time
      # helps mitigate use-after-free vulnerabilaties
      "init_on_alloc=1"
      "init_on_free=1"
      # randomizes page allocator freelist, improving security by
      # making page allocations less predictable
      "page_alloc.shuffle=1"
      # enables Kernel Page Table Isolation, which mitigates Meltdown and
      # prevents some KASLR bypasses
      "pti=on"
      # randomizes the kernel stack offset on each syscall
      # making attacks that rely on a deterministic stack layout difficult
      "randomize_kstack_offset=on"
      # disables vsyscalls, they've been replaced with vDSO
      "vsyscall=none"
      # disables debugfs, which exposes sensitive info about the kernel
      "debugfs=off"
      # certain exploits cause an "oops", this makes the kernel panic if an "oops" occurs
      "oops=panic"
      # Neither "module.sig_enforce=1" nor "lockdown=confidentiality" belongs
      # here: since 26.11 the kernel builds with CONFIG_MODULE_SIG_ALL=y but
      # CONFIG_MODULE_SIG_KEY="" and CONFIG_SYSTEM_TRUSTED_KEYS="", so nixpkgs
      # modules carry an empty signature. Both parameters make the kernel
      # refuse every module that fails verification (lockdown blocks module
      # signatures at every level from integrity upwards). The initrd then
      # loads neither nvme nor usbhid, the LUKS devices never appear and the
      # passphrase prompt is never reached. Kernels before 7.3.7 had
      # CONFIG_MODULE_SIG unset, so both parameters only looked harmless.
      # Bring them back only together with a kernel that signs its modules
      # with a key of our own and has that key enrolled.
      # "rd.udev.log_level=3"
      # "udev.log_priority=3"
    ];

    blacklistedKernelModules = [
      # Obscure networking protocols
      "dccp"   # Datagram Congestion Control Protocol
      "sctp"  # Stream Control Transmission Protocol
      "rds"  # Reliable Datagram Sockets
      "tipc"  # Transparent Inter-Process Communication
      "n-hdlc" # High-level Data Link Control
      "ax25"  # Amateur X.25
      "netrom"  # NetRom
      "x25"     # X.25
      "rose"
      "decnet"
      "econet"
      "af_802154"  # IEEE 802.15.4
      "ipx"  # Internetwork Packet Exchange
      "appletalk"
      "psnap"  # SubnetworkAccess Protocol
      "p8023"  # Novell raw IEE 802.3
      "p8022"  # IEE 802.3
      "can"   # Controller Area Network
      "atm"
      # Various rare filesystems
      "cramfs"
      "freevxfs"
      "jffs2"
      "hfs"
      "hfsplus"
      "udf"

    ];
  };
}

