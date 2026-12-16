# Gastario

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/marca/lockup-gastario-oscuro.svg">
  <img src="docs/marca/lockup-gastario.svg" alt="Gastario" height="64">
</picture>

App iOS que registra cada pago con Apple Pay y cada Yappy, y permite anotar en qué fue cada movimiento respondiendo desde la notificación.

> **Documentos del proyecto.** El qué y el porqué están en [`INTENT.md`](INTENT.md); el cómo y el orden, en [`SPEC.md`](SPEC.md). Este README solo explica cómo compilar y verificar. Si contradice al spec, gana el spec.

## Estado

| Fase | Estado |
|---|---|
| 0. Fundación | Cerrada |
| 1. Parsers | Cerrada |
| 2. Captura ([`docs/shortcuts.md`](docs/shortcuts.md)) | Implementada. 📱 Verificado: una compra con Apple Pay quedó guardada con monto, comercio, tarjeta y ubicación. Faltan el resto de las verificaciones 📱 del gate |
| 3. Notificaciones | Implementada. 📱 Verificado: AC-8 (responder con la app cerrada guarda la nota) y tocar la notificación (C15, cambiado por C21), con la app en segundo plano o cerrada: abre el detalle con el cursor en el campo de nota. Falta: AC-1 con un pago, AC-7/12 y que un duplicado no notifique |
| 4. Revisión y edición | Implementada. Fixtures comparados con un cuerpo crudo real. Sin nota, el detalle tiene un campo para escribirla sin abrir "Editar" ([`SPEC.md`](SPEC.md#fase-4--revisión-y-edición)). 📱 Verificado: borrar y la nota desde el detalle. Falta: AC-9, AC-13, AC-14, AC-18 |
| 4a. Búsqueda y período ([`SPEC.md`](SPEC.md#fase-4a--búsqueda-y-período)) | Implementada (C19). Buscar por comercio, nota o monto, y filtrar por mes o rango; el resumen sigue al período. Falta: job `macos` de CI y AC-32, AC-33 y AC-34 en el iPhone |
| 5. Exportar y respaldo (iCloud Drive) | Implementada. 📱 Verificado: AC-11 ("Exportar ahora" abre en Numbers). Falta: AC-21 (auto-export, requiere cuenta pagada) y export fallido |
| 5a. `id` en el CSV ([`SPEC.md`](SPEC.md#fase-5a--id-en-el-csv)) | Propuesta (C22), pendiente de confirmar. Contrato con Guardametas en [`docs/contrato-guardametas.md`](docs/contrato-guardametas.md) |
| 6. Adjuntos (foto, PDF, link, QR de factura) | Implementada. 📱 Verificado: QR, PDF, foto y borrar un adjunto. Falta: AC-19 (PDF de 5 MB tras reabrir), AC-15 completo y captura durante el flujo de adjuntar |
| 7. Transición | En curso: período en paralelo. Herramienta de comparación lista ([cómo usarla](#transición-fase-7)). Primera comparación (28/10): faltan en Gastario 2 pagos con tarjeta que el CSV viejo sí tiene ([detalle](SPEC.md#fase-7--transición-operativa)). No se puede cerrar hasta investigarlos con la Fase 7a |
| 7a. Bitácora de captura ([`SPEC.md`](SPEC.md#fase-7a--bitácora-de-captura)) | Implementada; falta verificarla en el iPhone. Bloquea el cierre de la Fase 7 |
| 7b. Aviso de vencimiento de la firma ([`SPEC.md`](SPEC.md#fase-7b--aviso-de-vencimiento-de-la-firma)) | Implementada (C18). Con la cuenta gratis, Ajustes dice cuándo vence la app, la lista avisa con menos de 48 h y llega una notificación 24 h antes. Falta verificarla en el iPhone |
| 7c. Bandeja de capturas ([`SPEC.md`](SPEC.md#fase-7c--bandeja-de-capturas)) | Implementada (C20). El atajo deja cada captura en `iCloud Drive/Gastario-Bandeja/` antes de llamar a Gastario, y la app recupera lo que no se guardó (app vencida, intent que no corrió), con ubicación si el atajo la alcanzó a escribir. "Pegar correo de Yappy" en el menú +; "Desactivar capturas" en el menú Debug para probarla. Atajos en [`docs/shortcuts.md`](docs/shortcuts.md). Q9 respondida salvo `Save File` dentro de la automatización de Wallet. 📱 Verificado: elegir la carpeta; un Yappy ya guardado pasa a `Procesados/` sin duplicarse; un Yappy enviado con las capturas desactivadas se recupera con todos sus campos y llega el aviso, y un archivo que ya estaba no se duplica (AC-38); "Pegar correo de Yappy" (AC-39) y lo borrado no vuelve (AC-40). Falta: Wallet (Q9, AC-35, AC-37, prueba C) y modo avión |
| 8. Tipo y categoría (v2) | Especificada ([`SPEC.md`](SPEC.md#fase-8--tipo-y-categoría)). Sigue después de la Fase 7 o en paralelo |
| 9. Reglas y sugerencias (v2) | Especificada. Bloqueada por Q6 |
| 10. Dividir movimientos (v2) | Especificada |
| S1. Spike: correos de factura | Listo para arrancar: atajo de censo en [`docs/shortcuts.md`](docs/shortcuts.md#diagnóstico-de-facturas-spike-s1-temporal), bitácora en [`docs/spikes/invoice-emails.md`](docs/spikes/invoice-emails.md). En paralelo con la Fase 7 |
| 11. Facturas por correo (v1.1) | Especificada, sujeta al resultado de S1 |

Cambio propuesto pendiente de confirmar: [C22](SPEC.md#2-cambios-propuestos-a-intentmd) (`id` en el CSV y contrato con Guardametas). Preguntas abiertas ([§5](SPEC.md#5-preguntas-abiertas-bloquean-la-fase-indicada)): Q6 (contrapartes reales de tarjeta, bloquea la Fase 9), Q7 (cuenta de correo de las facturas, bloquea S1), Q8 (asignación automática de facturas, bloquea la Fase 11) y Q9 (cómo guarda Atajos el registro de la bandeja, bloquea la Fase 7c). Detalle de cada fase en el [mapa de fases](SPEC.md#mapa-de-fases).

## Requisitos

| | Versión |
|---|---|
| Mac de build | Xcode 26 o posterior (Swift 6) |
| App | iOS 26+ (iPhone); deployment target en [`SPEC.md` §2, C12](SPEC.md#2-cambios-propuestos-a-intentmd) |
| Cuenta de Apple | Developer pagada: iCloud Documents no está disponible con una cuenta gratis, y la firma gratis vence a los 7 días. Con cuenta gratis, reinstala antes de la fecha que muestra Ajustes → Firma ([Fase 7b](SPEC.md#fase-7b--aviso-de-vencimiento-de-la-firma)): vencida, la app no abre y los atajos pierden capturas |
| Herramientas | [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) |

## Primeros pasos

```bash
# 1. Team ID para firmar (archivo local, fuera de git)
cp Configs/Local.xcconfig.example Configs/Local.xcconfig
#    edita DEVELOPMENT_TEAM con tu Team ID

# 2. Generar el proyecto
xcodegen generate
open Gastario.xcodeproj
```

Con el Team ID puesto y firma automática, Xcode registra el App Group `group.com.renandiaz.Gastario` la primera vez que compilas en el iPhone. En la consola de Xcode, el arranque imprime la ruta del store: debe contener `Shared/AppGroup`.

Lo mismo pasa con el contenedor de iCloud `iCloud.com.renandiaz.Gastario`, que usa el respaldo. **Con un equipo personal (cuenta gratis)** Xcode no puede firmar: "Personal development teams … do not support the iCloud capability". Mientras tanto, descomenta `GASTARIO_ENTITLEMENTS` en tu `Configs/Local.xcconfig` (ver `Local.xcconfig.example`): la app firma sin iCloud, el respaldo automático queda deshabilitado y "Exportar ahora" sigue ofreciendo el CSV para compartir. Si la carpeta "Gastario" no aparece en Archivos → iCloud Drive después del primer export, sube `CURRENT_PROJECT_VERSION` en `Configs/Base.xcconfig` y reinstala: iOS solo vuelve a leer `NSUbiquitousContainers` cuando cambia el número de build.

Vuelve a correr `xcodegen generate` cada vez que agregues o quites archivos o cambies `project.yml`.

## Transición (Fase 7)

Al final del período en paralelo, compara el export de Gastario con los dos CSVs viejos ([`SPEC.md`, Fase 7](SPEC.md#fase-7--transición-operativa)). En la Mac:

```bash
swift run --package-path Tools/TransitionReport transition-report \
  --gastario Gastario.csv --tarjeta pagos_con_tarjeta.csv --yappy yappy_each.csv \
  --desde 2026-10-16 > /tmp/comparacion.md
```

- `Gastario.csv` sale de "Exportar ahora" en Ajustes. Los otros dos son los CSVs que escriben los atajos viejos.
- `--desde` es el **primer día completo** en paralelo. Sin `--desde`, empieza el primer día con capturas en Gastario, y lo que el CSV viejo tenga ese día antes de instalar sale como perdido. `--hasta` es opcional.
- Exporta al final del día: lo que entre en los CSVs viejos después del export sale como perdido en Gastario.
- La salida es Markdown: conteos y sumas por día, discrepancias fila por fila con una pista de clase y las filas del CSV viejo de Yappy que no son movimientos. Va a `docs/transition-report.md`, completando la columna *Clase*.
- Los CSVs tienen datos personales: no los subas al repo.

## Verificación

```bash
scripts/verify.sh
```

Es lo mismo que corre CI (GitHub Actions, en cada push a `main` y en cada commit de un PR; a mano con "Run workflow" en cualquier rama). Si el cambio es solo de documentación (`*.md`), no corre ningún job, y `macos` solo corre si pasó `linux`: cada minuto de macOS cuesta 10 del cupo de Actions:

| Job | Runner | Qué verifica |
|---|---|---|
| `linux` | `swift:6.4.1-noble` | `GastarioParsing` solo importa `Foundation`; `swift test` de `GastarioParsing` y de `Tools/TransitionReport` |
| `macos` | `macos-26` | Lo anterior + `swift test` de `GastarioCore` + build de la app en Debug y Release, sin firmar |

Si falta `project.yml` o alguno de los paquetes, `verify.sh` falla: no omite nada.

### Sesiones de Claude Code en la nube

[`.claude/hooks/session-start.sh`](.claude/hooks/session-start.sh) instala Swift para Linux al iniciar la sesión, así el agente puede correr `verify.sh` (la parte de Linux). Necesita que la política de red del environment permita `download.swift.org`; si no, avisa y la sesión sigue sin Swift.

## Estructura

```
gastario/
├── INTENT.md, SPEC.md       # qué y por qué / cómo y en qué orden
├── project.yml              # XcodeGen: fuente de verdad del proyecto
├── Configs/                 # xcconfig y entitlements (con y sin iCloud); Local.xcconfig fuera de git
├── Gastario/                # target iOS
│   ├── Assets.xcassets/     # ícono de la app (clara, oscura, tintada)
│   ├── App/                 # arranque, AppDelegate, contenedor SwiftData en el App Group
│   ├── Intents/             # App Intents de captura (tarjeta y Yappy)
│   ├── Notifications/       # notificaciones con respuesta y aviso de vencimiento de la firma
│   ├── Movements/           # lista, detalle, edición y entrada manual
│   ├── Export/              # respaldo semanal del CSV en iCloud Drive
│   ├── Inbox/               # bandeja de capturas: conciliación al abrir y al final de cada intent
│   ├── Attachments/         # adjuntos: foto, PDF, link y QR
│   ├── Settings/            # firma, re-parseo, respaldo, bandeja y bitácora de captura
│   └── Debug/               # menú Debug: muestras, borrar todo, notificación de prueba (C15) y desactivar capturas (Fase 7c)
├── Packages/
│   ├── GastarioParsing/     # parsers puros, solo Foundation, probados también en Linux
│   └── GastarioCore/        # SwiftData y servicios, solo plataformas Apple; Diagnostics/ es la bitácora de captura; Signing/, el vencimiento de la firma; Inbox/, la bandeja de capturas
├── Tools/
│   └── TransitionReport/    # Fase 7: compara el export con los CSVs viejos (Mac y Linux)
├── docs/
│   ├── shortcuts.md         # cómo configurar los atajos de captura
│   ├── contrato-guardametas.md # qué viaja de Gastario a Guardametas (CSV y API v1.1)
│   ├── spikes/              # bitácoras de spikes (S1: correos de factura)
│   └── marca/               # ícono y lockup en SVG, capas para Icon Composer
├── scripts/verify.sh
├── .github/workflows/ci.yml # jobs linux y macos
└── .claude/                 # hook de inicio para sesiones en la nube
```

Detalle en [`SPEC.md` §3](SPEC.md#3-arquitectura-y-convenciones-aplican-a-todas-las-fases).
