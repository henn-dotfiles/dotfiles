#!/bin/bash
# Apply custom fan curve on Lenovo LOQ 15IRX9 (legion_laptop driver).
# Needs: options legion_laptop allow_unvalidated_fancurve=1 (/etc/modprobe.d/legion-laptop-fancurve.conf)
# Curve units: pwm = RPM/100 * 2.55 (EC stores 100-RPM steps).
# Only in the custom platform profile (purple LED), which TLP sets for its performance
# profile (/etc/tlp.d/60-loq-profiles.conf). legion-fancurve.path starts this on every
# TLP profile change; the EC loads its own curve whenever it enters custom mode.
set -u
PP=/sys/class/platform-profile/platform-profile-0/profile
# TLP may still be applying the profile: wait up to 5s for custom.
for i in $(seq 1 25); do [ "$(cat $PP 2>/dev/null)" = custom ] && break; sleep 0.2; done
[ "$(cat $PP 2>/dev/null)" = custom ] || { echo "platform profile $(cat $PP 2>/dev/null), not custom: skipping"; exit 0; }
for i in $(seq 1 100); do
  H=$(dirname "$(grep -l legion_hwmon /sys/class/hwmon/*/name 2>/dev/null | head -1)" 2>/dev/null)
  [ -n "$H" ] && [ -e "$H/pwm1_auto_point1_pwm" ] && break; sleep 0.2
done
[ -e "$H/device/powermode" ] || { echo "legion hwmon not found"; exit 1; }
# Temps reset on reboot (firmware picks 70/80/90/97... or 70/73/77/80...), so set them too.
# Faster ramp: full fan (~5100 RPM) from 80C.
TEMPS=(70 73 77 80 84 84 92 95 99 100)
CURVE=(35 86 122 130 130 130 130 130 130 130)   # ~1400 3400 4800 5100 RPM...
matches() {
  for i in $(seq 1 10); do
    [ "$(cat "$H/pwm1_auto_point${i}_temp")" = "${TEMPS[$((i-1))]}" ] || return 1
    [ "$(cat "$H/pwm1_auto_point${i}_pwm")" = "${CURVE[$((i-1))]}" ] || return 1
  done
}
report() { echo "$1: powermode=$(cat $H/device/powermode) curve=$(for i in $(seq 1 10); do printf '%s@%sC ' $(cat $H/pwm1_auto_point${i}_pwm) $(cat $H/pwm1_auto_point${i}_temp); done)"; }
sleep 1   # let the EC finish entering custom mode (powermode 255) before writing
matches && { report "already applied"; exit 0; }
# EC drops writes that come too fast: try short gaps first, then slower passes.
for gap in 0.2 0.5 1; do
  for i in $(seq 1 10); do
    echo "${TEMPS[$((i-1))]}" > "$H/pwm1_auto_point${i}_temp"; sleep "$gap"
    echo "${CURVE[$((i-1))]}" > "$H/pwm1_auto_point${i}_pwm"; sleep "$gap"
  done
  matches && { report "applied (gap ${gap}s)"; exit 0; }
done
report "FAILED to verify"; exit 1
