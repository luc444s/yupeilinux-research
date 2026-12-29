# Fix de arranque: eliminar test de color “ARCH”

- Problema: `yupei-display-prime.service` ejecuta
  `/usr/local/bin/kmsatomic-archpad 2 2` antes de GNOME. Esa utilidad realizaba
  el modeset atómico de dos planos necesario para estabilizar el panel, pero
  pintaba barras de color y un banner ASCII “ARCH” durante 2 segundos.
- Solución aplicada en la tablet: se sustituyó el binario por
  `kmsatomic-archpad-black` (fuente `kmsatomic-black.c`), idéntico en la
  secuencia KMS de dos planos y duración, pero con framebuffer negro
  (`memset(px, 0, cd.size)`), sin barras ni banner.
- Binario nuevo: `/usr/local/bin/kmsatomic-archpad`
  SHA-256 `734a5333b11726631e8d002e068c3f933dd36f1f6d2fc19e2f210340dbb3209f`.
- Backup del original: `/root/kmsatomic-archpad.orig-20261220`
  SHA-256 `b7374e30c5c552befa2b21c8ca61cc0b50cac4f6f495e5ce47d52d1914806bef`.
- Servicio `yupei-display-prime.service` se mantiene habilitado para evitar el
  falso `PANEL_DEAD` al primer unblank de GNOME. Se aplica en el siguiente
  arranque de Debian.
- Evidencia de instalación: `install-display-prime-black.log`.
