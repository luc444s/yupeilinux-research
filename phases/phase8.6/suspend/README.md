# Automatic s2idle

This policy turns a persistent panel-off state into real kernel suspend. It does
not enable the experimental `deep` mode.

- Ten-second debounce after DPMS becomes `Off`.
- `MemorySleepMode=s2idle` is explicit.
- Bluetooth is rfkill-blocked before its services are stopped, allowing the
  vendor attach loop to detach cleanly and return the GENI UART to runtime PM;
  prior service state is restored afterward.
- The existing pogo governor cuts L22 before the suspend delay expires. The
- The existing pogo governor cuts L22 before the suspend delay expires. Because
  the vendor nanosic driver otherwise produces an immediate spurious wake on
  IRQ 246 (`8030_io_irq`), wakeup for I2C device `5-004c` is disabled only for
  the suspend interval and restored on resume. The driver remains bound.
- Wi-Fi remains configured and uses the driver's system-suspend path, preserving
  network state after resume.

For controlled tests only, writing a duration to
`/run/yupei-suspend-rtc-seconds` makes the pre-sleep hook arm RTC after radio
cleanup. This avoids consuming the alarm interval during Bluetooth teardown.

Install with `install.sh`. The installer enables but deliberately does not start
the daemon: first run a guarded RTC wake test, inspect `suspend_stats` and dmesg,
then start `yupei-auto-suspend.service`.
