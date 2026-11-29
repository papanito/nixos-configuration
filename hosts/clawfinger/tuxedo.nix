{
  inputs,
  pkgs,
  ...
}:
# Fan/EC ownership: tuxedo-control drives the fan curve over /dev/tuxedo_io and clears
# the EC fan-ownership bit (0x0751 bit 0x40) on every tick, so it must stay the only
# fan controller — the module force-disables tuxedo-rs/tailord, and TCC's tccd, tlp,
# tuned and auto-cpufreq may not be added beside it. CPU policy stays with
# power-profiles-daemon, which on this board only drives intel_pstate EPP.
#
# The daemon writes fan duty only for model ids in its known-models registry. Ours
# (0x18, InfinityBook Pro Gen8 MK1) is added by the patch below, so bumping the pinned
# flake rev means re-checking that hunk — a registry miss degrades silently to
# read-only mode.
let
  tuxedoControl =
    inputs.tuxedo-control.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs
      (_: {
        patches = [ ./tuxedo-control/0001-register-model-0x18.patch ];
      });
in
{
  imports = [ inputs.tuxedo-control.nixosModules.default ];

  hardware.tuxedo-drivers.enable = true;

  services.tuxedo-control = {
    enable = true;
    package = tuxedoControl;
    # "Quiet": 0 % up to 50 °C, 20 % at 51 °C, 33 % at 70 °C, 70 % at 85 °C. The daemon's
    # own floor overrides the curve from 75 °C (30 % at 75, 60 % at 85), and the driver
    # clamps duties under ~25 % upward (off below ~12 %), so the quiet band is
    # effectively off-or-25 %.
    defaultProfile = "Quiet";
    # white:kbd_backlight, max_brightness = 2. Brightness only — the colour cycle that
    # tailord used to run is gone.
    keyboard.backlight.brightness = 2;
  };

  environment.systemPackages = [ tuxedoControl ];
}
