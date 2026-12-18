# YUPEILINUX — CONTINUACIÓN FASE 5.7–5.10

## OBJETIVO GENERAL

Continuar el desarrollo de YupeiLinux sobre Xiaomi Pad 8 (yupei, SM8735), implementando y validando los mecanismos nativos de bajo consumo de Qualcomm hasta conseguir una comparación energética reproducible contra HyperOS stock.

No detenerse después de cada checkpoint si las pruebas son satisfactorias. Continuar secuencialmente, documentando resultados, limitaciones y regresiones.

## ESTADO BASE VALIDADO

- Rootfs v22 inmutable.
- Kernel 6.6.118-4k #20.
- systemd running, 0 unidades fallidas.
- KMI compatible con módulos vendor.
- Debian 13 ARM64 nativo.
- Aceleración gráfica Vulkan Turnip y Zink.
- Wayland nativo.
- Governor CPUIdle menu.
- qcom_lpm y qcom_stats descargados.
- CDSP offline.
- SHA del rootfs intacto.

Resultados del checkpoint 5.6 sin USB:

- E_A: 603.4 ± 13.8 mW.
- E_B: 634.1 ± 18.9 mW.
- E_C: 666.6 ± 8.1 mW.
- E_D: 711.5 ± 14.8 mW.

Resultados con USB conectado, escenario B:

- menu: 287.5 ± 18.3 mW netos de batería.
- qcom_lpm habilitado: 135.1 ± 28.1 mW netos de batería.
- qcom_lpm deshabilitado: 652.6 mW netos de batería.
- Residencia APSS RPMh con qcom_lpm: 79–81 %.
- Residencia APSS RPMh con menu: 0 %.

No confundir corriente neta de batería con consumo total cuando VBUS está presente.

---

# FASE 5.7 — SUSPEND-TO-RAM Y RESUME

## 5.7.1 — Auditoría de suspensión

Inspeccionar:

- /sys/power/state
- /sys/power/mem_sleep
- /sys/power/wakeup_count
- /sys/power/suspend_stats/
- /sys/kernel/debug/wakeup_sources
- /sys/kernel/debug/qcom_stats/
- PM QoS.
- Runtime PM.
- Wakeup IRQs.
- PSCI suspend.
- RPMh y estados de plataforma.
- Estado de subsistemas Qualcomm.
- Configuración del kernel relacionada con suspend, freezer y PM.

Determinar qué modalidades están realmente disponibles: freeze, s2idle, shallow o deep.

No asumir que la presencia de mem implica suspensión profunda funcional.

## 5.7.2 — Preparar recuperación

Antes de cualquier suspensión:

- Garantizar una ruta de recuperación mediante bootloader o reinicio físico.
- Mantener disponible la imagen de arranque estable.
- No modificar particiones críticas.
- Preparar captura de pstore/ramoops si está disponible.
- Registrar el estado previo de todos los subsistemas.
- Preparar scripts de prueba autónomos.
- Verificar si RTC wakealarm está soportado.
- No depender exclusivamente de Telnet, SSH o USB para despertar el dispositivo.

## 5.7.3 — Pruebas progresivas

Realizar ciclos de suspensión y reanudación de:

- 5 segundos.
- 15 segundos.
- 30 segundos.
- 60 segundos.
- 5 minutos.
- 15 minutos.
- 30 minutos.

Comenzar con la modalidad menos agresiva disponible.

Validar después de cada resume:

- Pantalla y DRM.
- GPU Adreno.
- Vulkan.
- Wayland y Mutter.
- Pantalla táctil.
- Wi-Fi.
- Bluetooth.
- Audio.
- Sensores.
- USB.
- Carga y batería.
- systemd.
- Integridad del filesystem.
- Ausencia de kernel oops, panic y errores SCM.

Distinguir claramente entre CPUIdle profundo, suspensión del APSS y suspensión completa del sistema.

## 5.7.4 — Diagnóstico de bloqueadores

Si la suspensión falla:

- Identificar el dispositivo o subsistema responsable.
- Inspeccionar callbacks suspend/resume.
- Analizar wakeup sources y PM QoS.
- Revisar dependencias de interconnect.
- Revisar controladores USB, UCSI, UART, WLAN, Bluetooth, KGSL y display.
- Comparar con los mecanismos utilizados por HyperOS.

No deshabilitar protecciones térmicas, reguladores críticos ni controladores esenciales para forzar resultados.

Entregables:

- SUSPEND_RESUME.md
- SUSPEND_BLOCKERS.md
- WAKEUP_SOURCES.md
- Scripts reproducibles.
- Evidencia cruda.
- Matriz de compatibilidad suspend/resume.

---

# FASE 5.8 — INTEGRACIÓN NATIVA DE QUALCOMM LPM

## 5.8.1 — Crear perfil experimental

Mantener v22 inmutable.

Crear un nuevo perfil experimental reversible y, una vez validado, generar un nuevo artefacto versionado.

Integrar:

- qcom_lpm.
- qcom_stats.
- sleep_disabled=0.
- prediction_disabled=0, únicamente si está soportado y validado.
- Orden correcto de inicialización de módulos.
- Servicios systemd necesarios.
- Telemetría de plataforma.

No habilitar automáticamente módulos experimentales que hayan fallado previamente.

## 5.8.2 — Validación sin USB

Repetir los escenarios A–D con qcom_lpm habilitado y USB físicamente desconectado.

> **Estado 2026-04-13:** A, B y C medidos (5×300 s cada uno, evidencia en `evidence/phase5.8_lpm_*`). D descartado por el usuario y no medido. Ver `QCOM_LPM_INTEGRATION.md` para resultados, anomalía de B y limitaciones.
>
> **Estado 2026-12-18:** perfil persistente separado `phase5.8-qcom-lpm-persist-v1` construido (SHA256 `01e946f9…f05556`) y verificado en dos arranques (`evidence/phase5.8_persist_20261218T234000Z/`): `qcom_lpm` cargado y `sleep_disabled=0` persisten tras reinicio. v22 y la imagen de boot siguen intactas. **La suspensión completa del sistema NO está validada**; solo hay sondas preliminares de 5 s y el `WARNING` de `deep` sigue sin resolver. Fase 5.8.3 (estabilidad) y la repetición de B quedan pendientes.

A: Wi-Fi OFF, Bluetooth OFF.

B: Wi-Fi asociada, Bluetooth OFF.

C: Wi-Fi OFF, Bluetooth ON con HID idle.

D: Wi-Fi asociada, Bluetooth ON con HID idle.

Para cada escenario:

- Mínimo 5 ejecuciones independientes.
- Ventana de estabilización previa.
- Mediciones de al menos 5 minutos.
- Muestreo suficientemente espaciado para minimizar perturbaciones.
- Captura de temperatura y voltaje.
- Corriente de batería.
- Contadores RPMh antes y después.
- Residencia CPUIdle.
- IRQ/s.
- Wakeups.
- Estado de subsistemas.

Calcular media, mediana, desviación estándar, percentiles e intervalos de confianza cuando corresponda.

Comparar contra los resultados originales de v22.

## 5.8.3 — Estabilidad

Validar:

- 10 arranques consecutivos.
- 30 ciclos suspend/resume, si la suspensión está soportada.
- 1 hora de idle.
- 1 hora de escritorio activo.
- Carga CPU.
- Carga GPU.
- Reproducción multimedia.
- Conexión y reconexión Wi-Fi.
- Bluetooth HID.
- Conexión y desconexión USB.
- Carga de batería.

Comprobar que qcom_lpm no introduce regresiones de latencia, rendimiento, estabilidad o temperatura.

Entregables:

- QCOM_LPM_INTEGRATION.md
- POWER_PROFILE.md
- STABILITY_REPORT.md
- Nuevo rootfs versionado si supera las pruebas.
- SHA256 del artefacto.
- Procedimiento de rollback.

---

# FASE 5.9 — OPTIMIZACIÓN ENERGÉTICA DE PLATAFORMA

Objetivo experimental: conseguir menos de 300 mW de consumo real de batería, sin USB, pantalla apagada y Wi-Fi asociada.

No manipular las condiciones para aparentar que se ha alcanzado el objetivo.

## 5.9.1 — CPU y scheduler

Investigar:

- WALT y su compatibilidad con el kernel actual.
- Governors CPUFreq disponibles.
- Frecuencias mínimas por política.
- Scheduler wakeups.
- CPU affinity.
- IRQ affinity.
- Migración entre clusters.
- PM QoS.
- Timer wakeups.
- Frecuencia de polling de servicios.

Comparar alternativas mediante pruebas A/B.

No asumir que una frecuencia menor implica necesariamente menor energía total.

## 5.9.2 — Subsistemas Qualcomm

Auditar:

- APSS.
- ADSP.
- ADSP Island.
- CDSP.
- WPSS.
- Modem.
- AOSD.
- CXSD.
- DDR.
- RPMh.
- Interconnect.
- DCVS.

Determinar qué subsistemas mantienen votos activos y cuáles pueden entrar legítimamente en estados de bajo consumo.

Mantener CDSP offline salvo que exista evidencia nueva de beneficio.

No forzar apagados de subsistemas sin conocer sus dependencias.

## 5.9.3 — Conectividad

Investigar:

- Wi-Fi power save.
- Firmware WLAN.
- Intervalos DTIM.
- Escaneos periódicos.
- Tráfico multicast y broadcast.
- Bluetooth BLE idle.
- UART runtime suspend.
- Reconexión HID.
- Wakeups de NetworkManager.

Mantener conectividad funcional durante las pruebas.

## 5.9.4 — Display y GPU

Validar:

- DPMS.
- Runtime suspend de KGSL.
- DRM/MSM.
- Votos de interconnect.
- Clocks del display.
- Reguladores.
- Backlight.
- Frecuencias de refresco disponibles.
- Comportamiento a 50 Hz, si está soportado.

Separar las pruebas de pantalla encendida de las pruebas de pantalla apagada.

## 5.9.5 — Userspace

Auditar:

- systemd timers.
- GNOME.
- Mutter.
- D-Bus.
- NetworkManager.
- PipeWire.
- Servicios de telemetría.
- Procesos periódicos.
- Escrituras a almacenamiento.
- Wakeups provocados por herramientas de medición.

No eliminar componentes funcionales únicamente para obtener un benchmark favorable.

Crear perfiles diferenciados si resulta necesario:

- Balanced.
- Power Saver.
- Performance.

Entregables:

- PLATFORM_POWER_OPTIMIZATION.md
- CPU_SCHEDULER_ANALYSIS.md
- SUBSYSTEM_POWER_REPORT.md
- POWER_PROFILES.md
- Matriz de ahorro individual y acumulado.

---

# FASE 5.10 — YUPEILINUX VS HYPEROS STOCK

## OBJETIVO

Determinar experimentalmente qué diferencias energéticas existen entre Debian nativo y HyperOS en el mismo hardware, bajo condiciones equivalentes.

No asumir de antemano que uno será superior.

## 5.10.1 — Condiciones controladas

Utilizar la misma tablet y batería.

Controlar:

- Nivel de batería comparable.
- Temperatura ambiente.
- Temperatura inicial del dispositivo.
- Voltaje de batería.
- Brillo real de pantalla, preferiblemente medido en nits.
- Frecuencia de refresco equivalente.
- Resolución.
- Mismo punto de acceso Wi-Fi.
- Intensidad de señal comparable.
- Mismo dispositivo Bluetooth.
- Mismas condiciones de tráfico.
- USB físicamente desconectado.
- Ausencia de cargadores.
- Tiempo de estabilización después del arranque.
- Aplicaciones y servicios activos documentados.

No comparar porcentajes de brillo entre sistemas como si fueran equivalentes.

No utilizar ADB por USB durante las ventanas de medición.

Preferir scripts locales autónomos y recuperar los resultados después de finalizar cada prueba.

## 5.10.2 — Matriz de pruebas

Ejecutar en ambos sistemas:

1. Pantalla apagada, radios desactivadas, awake idle.
2. Pantalla apagada, Wi-Fi asociada, awake idle.
3. Pantalla apagada, Bluetooth HID idle.
4. Pantalla apagada, Wi-Fi y Bluetooth activos.
5. Suspensión real con radios desactivadas.
6. Suspensión real con Wi-Fi habilitada.
7. Pantalla encendida, escritorio estático.
8. Pantalla encendida, brillo y refresco equivalentes.
9. Navegación web reproducible.
10. Reproducción de vídeo local H.264 1080p.
11. Reproducción de vídeo local HEVC.
12. Reproducción de vídeo local 4K, si ambos sistemas lo soportan.
13. Carga CPU monohilo equivalente.
14. Carga CPU multihilo equivalente.
15. Carga GPU Vulkan equivalente.
16. Suspensión prolongada de 8 horas.
17. Reanudación después de suspensión prolongada.

Separar awake idle de system suspend. Si HyperOS no permite aislar ambos estados de forma fiable sin alterar el comportamiento, documentarlo como limitación y no presentar una comparación directa de esos estados.

En cargas activas, medir tanto potencia como energía necesaria para completar el mismo trabajo.

## 5.10.3 — Telemetría común

Recopilar cuando esté disponible:

- Corriente de batería.
- Voltaje.
- Charge counter.
- Temperatura.
- CPUIdle.
- CPUFreq.
- APSS RPMh.
- Residencia de subsistemas.
- Wakeup sources.
- IRQ/s.
- CPU utilization.
- GPU utilization.
- Frecuencia GPU.
- Estado de Wi-Fi.
- Estado Bluetooth.
- Estado del display.
- Runtime PM.

Verificar las unidades y convenciones de signo de cada sistema.

Calcular potencia instantánea mediante corriente × voltaje e integrar la potencia durante el intervalo para obtener energía.

Contrastar con la variación del charge counter cuando sea suficientemente precisa.

Si la telemetría no es comparable, indicarlo expresamente.

## 5.10.4 — Metodología estadística

- Mínimo 5 repeticiones por escenario corto.
- Alternar el orden de los sistemas para reducir sesgos térmicos y de batería.
- Registrar duración exacta.
- No descartar muestras sin justificación documentada.
- Reportar media, mediana, desviación estándar e intervalos de confianza.
- Conservar todas las muestras crudas.
- Identificar diferencias menores que la incertidumbre experimental.
- No extrapolar autonomía sin indicar capacidad utilizada y supuestos.

## 5.10.5 — Informe comparativo final

Generar una tabla con:

- Escenario.
- HyperOS: potencia media.
- YupeiLinux v22: potencia media, cuando exista baseline comparable.
- YupeiLinux optimizado: potencia media.
- Diferencia absoluta.
- Diferencia porcentual.
- Incertidumbre.
- Residencia APSS.
- Temperatura.
- Observaciones.

Generar gráficas de:

- Consumo por escenario.
- Evolución temporal de potencia.
- Residencia CPUIdle.
- Residencia RPMh.
- Temperatura.
- Energía por tarea completada.
- Autonomía teórica.
- Consumo durante suspensión prolongada.

Responder con evidencia a las siguientes preguntas:

- ¿Cuánto consume HyperOS realmente sin USB?
- ¿Cuánto consume YupeiLinux en las mismas condiciones?
- ¿Qué mecanismos de Qualcomm explican las diferencias?
- ¿Se alcanzaron menos de 300 mW en awake idle con Wi-Fi asociada?
- ¿Cuál es el consumo real en suspend-to-RAM?
- ¿Qué subsistemas siguen impidiendo estados de menor consumo?
- ¿Qué optimizaciones son específicas de HyperOS?
- ¿Qué mecanismos pueden reproducirse en Debian sin romper la KMI?
- ¿Existe alguna regresión funcional o de rendimiento?
- ¿Cuál es el margen de optimización restante?

---

# RESTRICCIONES GENERALES

- Preservar la compatibilidad KMI con módulos vendor.
- No modificar particiones críticas de Android.
- No tocar XBL, ABL, Gunyah, hyp, persist, EFS ni firmware crítico.
- No desactivar protecciones térmicas o eléctricas.
- No introducir escrituras SCM experimentales.
- No forzar reguladores, clocks ni estados RPMh mediante registros sin documentación.
- No ocultar errores ni regresiones.
- No confundir residencia CPUIdle con suspensión de plataforma.
- No confundir potencia neta de batería con consumo total bajo alimentación USB.
- No declarar objetivos cumplidos mediante extrapolaciones.
- Mantener rollback verificable.
- Detener las pruebas ante corrupción, reinicios inesperados, temperaturas anómalas o pérdida de recuperación.
- No considerar una optimización válida si sacrifica funcionalidad sin documentarlo.

# ENTREGABLES FINALES

Dentro de phases/phase5.0/:

- SUSPEND_RESUME.md
- SUSPEND_BLOCKERS.md
- WAKEUP_SOURCES.md
- QCOM_LPM_INTEGRATION.md
- PLATFORM_POWER_OPTIMIZATION.md
- HYPEROS_COMPARISON.md actualizado.
- FINAL_POWER_BENCHMARK.md
- FINAL_STABILITY_REPORT.md
- POWER_PROFILES.md
- Scripts de reproducción.
- CSV de mediciones.
- Gráficas comparativas.
- Evidencia cruda.
- README.md actualizado.
- CHANGELOG.md actualizado.
- Rootfs final versionado.
- SHA256 de artefactos.
- Procedimiento de instalación y rollback.

Continuar desde el checkpoint 5.7 hasta completar la comparación contra HyperOS. Si una fase encuentra un bloqueo técnico, documentarlo, conservar el último estado estable y continuar únicamente con las pruebas independientes que puedan realizarse de manera segura.

El objetivo es obtener resultados científicamente reproducibles, no simplemente conseguir números bajos.
