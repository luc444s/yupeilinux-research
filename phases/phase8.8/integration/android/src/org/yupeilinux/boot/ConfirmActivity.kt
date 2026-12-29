package org.yupeilinux.boot

import android.app.Activity
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import java.io.BufferedReader
import java.io.InputStreamReader

/**
 * Confirmación explícita antes de reiniciar. Ejecuta primero
 * `yupei-boot linux --dry-run` como root para verificar el plan GPT/UFS y solo
 * habilita el reinicio si la verificación devuelve éxito. Al confirmar ejecuta
 * `yupei-boot linux`; no hay daemon ni polling.
 */
class ConfirmActivity : Activity() {
    private lateinit var status: TextView
    private lateinit var confirm: Button
    private lateinit var cancel: Button

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        }

        val pad = (24 * resources.displayMetrics.density).toInt()
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(pad, pad, pad, pad)
            setBackgroundColor(Color.rgb(18, 18, 22))
        }

        val title = TextView(this).apply {
            text = "YupeiLinux · Reiniciar en Debian"
            textSize = 24f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
        }
        status = TextView(this).apply {
            text = "Verificando estado con yupei-boot linux --dry-run…"
            textSize = 15f
            setTextColor(Color.rgb(220, 220, 230))
            setPadding(0, pad / 2, 0, pad)
        }
        val actions = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
        }
        confirm = Button(this).apply {
            text = "Reiniciar en Debian"
            isEnabled = false
            setOnClickListener { runRealSwitch() }
        }
        cancel = Button(this).apply {
            text = "Cancelar"
            setOnClickListener { finish() }
        }
        val lp = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT,
            ViewGroup.LayoutParams.WRAP_CONTENT
        )
        lp.setMargins(pad / 4, 0, pad / 4, 0)
        actions.addView(confirm, lp)
        actions.addView(cancel, lp)

        root.addView(
            title,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
        )
        root.addView(
            status,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
        )
        root.addView(
            actions,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
        )
        setContentView(root)
        runDryRun()
    }

    private fun suPath(): String? {
        val candidates = listOf(
            "/debug_ramdisk/su",
            "/system/bin/su",
            "/system/xbin/su",
            "/su/bin/su"
        )
        for (p in candidates) {
            if (java.io.File(p).exists()) return p
        }
        return null
    }

    private fun rootCommand(args: String): String {
        return "if [ -x /system/bin/yupei-boot ]; then YB=/system/bin/yupei-boot; " +
            "elif [ -x /data/adb/modules/yupei-boot/system/bin/yupei-boot ]; then " +
            "YB=/data/adb/modules/yupei-boot/system/bin/yupei-boot; else " +
            "echo 'yupei-boot no instalado en Magisk'; exit 127; fi; " +
            "\"\$YB\" $args"
    }

    private fun runRoot(args: String): Pair<Int, String> {
        val su = suPath() ?: return Pair(127, "No se encontró binario su de Magisk (/debug_ramdisk/su). Activa Magisk root y concede acceso solo a esta app.")
        return try {
            val pb = ProcessBuilder(su, "-c", rootCommand(args))
            pb.redirectErrorStream(true)
            val proc = pb.start()
            val out = StringBuilder()
            BufferedReader(InputStreamReader(proc.inputStream)).use { r ->
                var line = r.readLine()
                while (line != null) {
                    out.append(line).append('\n')
                    line = r.readLine()
                }
            }
            val rc = proc.waitFor()
            Pair(rc, out.toString().trim())
        } catch (e: Exception) {
            Pair(126, "Error ejecutando su: ${e.message}")
        }
    }

    private fun runDryRun() {
        Thread {
            val (rc, out) = runRoot("linux --dry-run")
            runOnUiThread {
                status.text = if (out.isBlank()) "Código de salida: $rc" else out
                confirm.isEnabled = rc == 0 && !isFinishing
                if (rc != 0) {
                    status.append("\n\nNo se habilitó el reinicio: la verificación falló.")
                } else {
                    status.append("\n\nPulsa «Reiniciar en Debian» para confirmar.")
                }
            }
        }.start()
    }

    private fun runRealSwitch() {
        confirm.isEnabled = false
        cancel.isEnabled = false
        status.text = "Ejecutando yupei-boot linux y reiniciando en Debian…"
        Thread {
            val (rc, out) = runRoot("linux")
            runOnUiThread {
                if (!isFinishing) {
                    status.text = buildString {
                        append("No se pudo completar el reinicio (código $rc).\n\n")
                        append(out)
                    }
                    // Si no hubo reboot, permitir reintentar/cancelar.
                    cancel.isEnabled = true
                    confirm.isEnabled = true
                }
            }
        }.start()
    }
}
