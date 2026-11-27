# Samsung SCX-3400 en Mac Apple Silicon (M1/M2/M3…)

Arreglo para la impresora **Samsung SCX-3400** conectada por USB a un Mac con Apple Silicon.
La impresora se detecta, pero al imprimir no hace nada y en la cola aparece **"Filter failed"**.
En Macs Intel el mismo driver funciona.

## Causa

El driver oficial *Samsung Universal Print Driver 3.93* tiene dos bugs:

1. **Ruta incorrecta en el PPD.** `eCMSLibFile` apunta a
   `/Library/Printers/Samsung/UPD/Filters/SCMS/libscmssc.dylib`, pero el instalador deja la librería en
   `/Library/Printers/Samsung/UPD/SCMS/`. Al fallar el `dlopen`, el filtro `rastertosec` sale con código 1 y no muestra ningún mensaje.
2. **Argumento que falta en `rastertosec`.** `DoPageProcessCMS()` llama a `GeneratePJL()` sin el
   6.º argumento (`copies`, que es `argv[4]`), así que `GeneratePJL` lee lo que haya en el registro `r9`. En Intel ese valor
   era casualmente un puntero válido. Bajo Rosetta 2 vale `NULL` y el filtro se cuelga en `atoi(NULL)`.
   (`DoPageProcessCMS3()` sí pasa el argumento.)

## Solución

- Se corrige la ruta en el PPD de la cola de CUPS y en el PPD del driver.
- Se parchea `rastertosec` (slice x86_64; se ejecuta con Rosetta). La llamada a `GeneratePJL` se redirige a un
  trampolín de 9 bytes, colocado en padding que no se ejecuta, con `mov r9, [rbp+0x10] ; jmp GeneratePJL`. El binario se vuelve a firmar
  con firma ad-hoc.

El parcheador comprueba los bytes originales antes de modificar nada y aborta si la versión del driver no coincide.
Este repositorio **no incluye ningún binario de Samsung**: el parche se aplica sobre el driver que ya tienes instalado.

## Requisitos

- Driver Samsung UPD **3.93** instalado (`/Library/Printers/Samsung/UPD/Version.plist` → `3.93.00`)
- Rosetta 2 (`softwareupdate --install-rosetta`)
- Impresora añadida en Ajustes → Impresoras con el driver "Samsung SCX-3400 Series"

## Instalación

```bash
sudo bash install.sh
```

Si lo ejecutas desde una terminal sin TTY, o el repo está en Escritorio/Documentos (protegidos por TCC), cópialo antes a otra carpeta:

```bash
S=/private/tmp/scx && mkdir -p $S && cp install.sh patch_rastertosec.py $S/ && \
osascript -e "do shell script \"bash $S/install.sh\" with administrator privileges"
```

Las copias de seguridad de los ficheros originales se guardan en `/Library/Printers/Samsung/UPD/backup-scx3400-fix`.
Si reinstalas o actualizas el driver de Samsung, tendrás que volver a ejecutar `install.sh`.

## Desinstalación

```bash
sudo bash uninstall.sh
```

## Ficheros

| Fichero | Qué hace |
|---|---|
| `install.sh` | Hace copia de seguridad, parchea el filtro, corrige los PPD y reinicia CUPS |
| `uninstall.sh` | Restaura los ficheros originales |
| `patch_rastertosec.py` | Parcheador: `patch_rastertosec.py <rastertosec_original> <salida>` |

Probado en un MacBook Air M1 con macOS 15 (Darwin 24.6) y la SCX-3400 por USB.
Puede que otros modelos que usan `rastertosec` y `DoPageProcessCMS` (los que tienen `eCMSMode: "1"` en su PPD) tengan el mismo problema. Solo se ha probado con la SCX-3400.
