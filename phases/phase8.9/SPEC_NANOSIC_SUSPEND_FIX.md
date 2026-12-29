# Phase 8.9 — Nanosic suspend wake fix

## Status

Implementation prepared offline. Installation and device reboot remain gated on
artifact verification and an explicit rollback path. Automatic suspend stays
disabled until validation completes.

## Problem

On Yupei, `s2idle` enters successfully but resumes immediately:

```text
PM: pm_system_irq_wakeup: 246 triggered 8030_io_irq
Resume caused by IRQ 246, 8030_io_irq
```

`5-004c/power/wakeup=disabled` does not prevent this. The vendor
`xiaomi_keyboard_pm_suspend()` callback unconditionally enables both:

1. `mdata->irq`, the normal Nanosic I2C data IRQ (`8030_io_irq`, IRQ 246);
2. `g_wakeup_irqno`, the driver's dedicated keyboard wake IRQ.

The normal data IRQ is asserted while the vendor suspend sequence manipulates
the sleeping/powered pogo MCU, so making it a system wake source causes the
immediate resume. The dedicated wake IRQ must remain unchanged.

## Required C change

Equivalent source-level change:

```c
static int xiaomi_keyboard_pm_suspend(struct device *dev)
{
    int ret;

    /* Do not arm mdata->irq: it is the noisy I2C data IRQ, not the
     * dedicated keyboard system-wakeup signal. */
    ret = enable_irq_wake(g_wakeup_irqno);
    mdata->dev_pm_suspend = true;
    return ret;
}

static int xiaomi_keyboard_pm_resume(struct device *dev)
{
    int ret;

    ret = disable_irq_wake(g_wakeup_irqno);
    mdata->dev_pm_suspend = false;
    complete(&mdata->dev_pm_suspend_completion);
    return ret;
}
```

No IRQ is disabled, freed, or unbound. Runtime keyboard operation is unchanged.

## Implementation constraint

The exact Yupei vendor source is not present in Xiaomi's kernel archive. A
public GPL Nanosic source confirms the same callback, but it is an older SDK and
must not be substituted wholesale. Therefore Phase 8.9 applies the two-instruction
equivalent change to the exact deployed ELF module:

- suspend call at `.text+0x7408`: `irq_set_irq_wake(mdata->irq, 1)` → success;
- resume call at `.text+0x7634`: `irq_set_irq_wake(mdata->irq, 0)` → success;
- their `R_AARCH64_CALL26` relocations become `R_AARCH64_NONE`;
- calls for `g_wakeup_irqno` at `0x742c` and `0x7654` remain intact.

The build workflow refuses every module except SHA-256
`241273c2fc7033694c02c5852df1fa0cba909db38ef96a00279400957652a431`.
The C patcher additionally verifies ELF architecture, section layout,
instructions and relocation types; the workflow records the resulting SHA-256.

## Safety requirements

1. Never unload/reload the live Nanosic modules; that caused a device reboot.
2. Keep the original module beside the patched artifact and externally archived.
3. Install only in Debian's `/opt/yupei/mods/vendor_dlkm`; never alter HyperOS.
4. Reboot to load the patch. Do not replace a live loaded module.
5. Keep `yupei-auto-suspend.service` disabled during validation.
6. First suspend test: USB disconnected, Bluetooth gracefully detached, RTC
   armed after radio teardown, 5 seconds.
7. Acceptance: suspend success increments, fail does not, wake cause is RTC,
   IRQ 246 is not a wake cause, keyboard works after resume.
8. Then test 20 seconds without RTC and wake by power button.
9. On boot failure or keyboard regression, restore the original file and reboot.

## Acceptance criteria

- Patched module has unchanged size, ELF structure, vermagic and symbol table.
- Exactly two AArch64 instructions and two relocation types differ.
- `g_wakeup_irqno` calls remain relocatable calls to `irq_set_irq_wake`.
- Three RTC cycles complete with no new suspend failure.
- A no-RTC cycle remains suspended for at least 20 seconds.
- Keyboard/touchpad reconnect and operate after every resume.
- Only after all checks pass may automatic `s2idle` be enabled.

## Artifacts

- Original SHA-256: `241273c2fc7033694c02c5852df1fa0cba909db38ef96a00279400957652a431`
- Patched SHA-256: `a386bab4968fae30412163317042604116b8de634af3cf3407b639c7dbfed21c`
- Patched size: 474256 bytes (unchanged)
- Original vendor vermagic is retained unchanged (`6.6.57-4k-gac38060c57b2`);
  this is the exact module already accepted by Yupei's `6.6.118-4k` kernel.
