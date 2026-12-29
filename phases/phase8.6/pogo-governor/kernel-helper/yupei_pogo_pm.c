// SPDX-License-Identifier: GPL-2.0
#include <linux/module.h>
#include <linux/miscdevice.h>
#include <linux/fs.h>
#include <linux/uaccess.h>
#include <linux/regulator/consumer.h>
#include <linux/regulator/driver.h>
#include <linux/delay.h>
#include "internal.h"

static struct regulator *pogo_vdd, *pogo_dvdd;

static void pogo_force_off(struct regulator *r)
{
    if (r)
        regulator_force_disable(r);
}

static int pogo_force_on(struct regulator *r)
{
    int ret;
    if (!r)
        return -ENODEV;
    /* The vendor driver keeps its own logical enable_count while the
     * hardware is force-disabled. Normalize the shared counter so the
     * regulator core performs the real hardware enable again. */
    r->enable_count = 0;
    r->rdev->use_count = 0;
    ret = regulator_enable(r);
    if (ret)
        pr_err("yupei_pogo_pm: enable %s failed: %d\n", r->supply_name, ret);
    return ret;
}

static ssize_t pogo_write(struct file *f, const char __user *buf,
                          size_t len, loff_t *ppos)
{
    char cmd[16];
    if (len == 0 || len >= sizeof(cmd))
        return -EINVAL;
    if (copy_from_user(cmd, buf, len))
        return -EFAULT;
    cmd[len] = 0;
    if (!strncmp(cmd, "off", 3)) {
        pogo_force_off(pogo_vdd);
        pogo_force_off(pogo_dvdd);
        return len;
    }
    if (!strncmp(cmd, "on", 2)) {
        int ret = pogo_force_on(pogo_vdd);
        if (ret)
            return ret;
        ret = pogo_force_on(pogo_dvdd);
        if (ret)
            return ret;
        msleep(10);
        return len;
    }
    if (!strncmp(cmd, "vdd_off", 7)) {
        pogo_force_off(pogo_vdd);
        return len;
    }
    if (!strncmp(cmd, "vdd_on", 6)) {
        int ret = pogo_force_on(pogo_vdd);
        if (ret)
            return ret;
        msleep(10);
        return len;
    }
    if (!strncmp(cmd, "dvdd_off", 8)) {
        pogo_force_off(pogo_dvdd);
        return len;
    }
    if (!strncmp(cmd, "dvdd_on", 7)) {
        int ret = pogo_force_on(pogo_dvdd);
        if (ret)
            return ret;
        msleep(10);
        return len;
    }
    return -EINVAL;
}

static const struct file_operations pogo_fops = {
    .owner = THIS_MODULE,
    .write = pogo_write,
};

static struct miscdevice pogo_misc = {
    .minor = MISC_DYNAMIC_MINOR,
    .name = "yupei_pogo_pm",
    .fops = &pogo_fops,
    .mode = 0600,
};

static int __init pogo_init(void)
{
    int ret;
    pogo_vdd = regulator_get(NULL, "pmxr2230_l22");
    if (IS_ERR(pogo_vdd)) {
        ret = PTR_ERR(pogo_vdd);
        pogo_vdd = NULL;
        pr_err("yupei_pogo_pm: vdd: %d\n", ret);
        return ret;
    }
    pogo_dvdd = regulator_get(NULL, "pmxr2230_l23");
    if (IS_ERR(pogo_dvdd)) {
        ret = PTR_ERR(pogo_dvdd);
        pogo_dvdd = NULL;
        regulator_put(pogo_vdd);
        pogo_vdd = NULL;
        pr_err("yupei_pogo_pm: dvdd: %d\n", ret);
        return ret;
    }
    ret = misc_register(&pogo_misc);
    if (ret)
        goto err;
    pr_info("yupei_pogo_pm: ready\n");
    return 0;
err:
    regulator_put(pogo_dvdd);
    regulator_put(pogo_vdd);
    return ret;
}

static void __exit pogo_exit(void)
{
    misc_deregister(&pogo_misc);
    if (pogo_dvdd)
        regulator_put(pogo_dvdd);
    if (pogo_vdd)
        regulator_put(pogo_vdd);
}

module_init(pogo_init);
module_exit(pogo_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Yupei pogo rail force power control");
