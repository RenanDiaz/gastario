# Atajos de captura

Cómo configurar los dos atajos que alimentan Gastario ([`SPEC.md` Fase 2](../SPEC.md#fase-2--captura-app-intents)). Se basan en las automatizaciones que ya existen y escriben los CSVs viejos.

> **Transición (2–3 semanas).** Los atajos siguen escribiendo el CSV viejo **en paralelo**. El `Append to Text File` va **antes** de la acción de Gastario: si Gastario falla, el atajo se detiene y la fila del CSV ya quedó escrita ([`INTENT.md`, Respaldo](../INTENT.md#respaldo)). Los Append se quitan en la Fase 7, después de comparar conteos.

> **Bandeja de capturas ([Fase 7c](../SPEC.md#fase-7c--bandeja-de-capturas)).** Cada atajo guarda una copia de la captura en `iCloud Drive/Gastario-Bandeja/` **antes** de `Current Location` y de Gastario, con un `Capture ID` que también le pasa a Gastario. Si Gastario no corre (app vencida) o el atajo se detiene, la app recupera la captura al abrirse. La bandeja es permanente: se queda cuando se retiren los Append.

Antes de empezar, abre Gastario una vez después de instalarla para que Atajos vea sus acciones. Para la bandeja, en Gastario → Ajustes → **Bandeja de capturas** → "Elegir carpeta", elige `iCloud Drive/Gastario-Bandeja` (el primer `Save File` la crea; también puedes crearla desde Archivos). La carpeta del atajo y la de Ajustes tienen que ser la misma: si cambias una, cambia la otra.

## Tarjeta (Apple Pay)

Automatización personal **Transaction** (Wallet): *When Any Card is tapped*, ejecutar inmediatamente, sin confirmar.

```
Format Date      Current Date, Custom: yyyyMMdd-HHmmss-SSS
Random Number    entre 1000 y 9999
Text             [Formatted Date]-[Random Number]          → renombrar: Capture ID
Format Date      Current Date, ISO 8601, con hora           → renombrar: Fecha ISO
Dictionary
    v        Number  1
    id       Text    Capture ID
    src      Text    card
    at       Text    Fecha ISO
    merchant Text    Merchant (de la transacción)
    amount   Text    Amount
    card     Text    Card or Pass
Save File        Dictionary
    Ask Where to Save           apagado
    Destino                     iCloud Drive (la raíz, no la carpeta Shortcuts)
    Subpath                     Gastario-Bandeja/card-[Capture ID].json
    Overwrite If File Exists    apagado
Current Location
Dictionary                   ← el mismo de arriba, más la ubicación
    v, id, src, at, merchant, amount, card    igual que arriba (mismas variables)
    city      Text    City (de Current Location)
    latitude  Number  Latitude
    longitude Number  Longitude
Save File        Dictionary
    Ask Where to Save           apagado
    Destino                     iCloud Drive
    Subpath                     Gastario-Bandeja/card-[Capture ID].json   (el mismo archivo)
    Overwrite If File Exists    encendido
Append to Text File          ← la acción actual del CSV viejo, solo mientras dure la Fase 7
Log Card Transaction
    Merchant     → Merchant (de la transacción)
    Amount       → Amount
    Card or Pass → Card or Pass
    City         → City (de Current Location)
    Latitude     → Latitude
    Longitude    → Longitude
    Capture ID   → Capture ID
```

- **El `Save File` va antes de `Current Location`.** Si la ubicación falla y detiene el atajo, o si Gastario no abre, la captura ya quedó en la bandeja.
- El mismo `Capture ID` va en el nombre del archivo, en el diccionario y en Gastario: así la app sabe que ese archivo ya está guardado y no lo duplica.
- **El segundo `Save File` reescribe el mismo archivo con la ubicación**, para que una captura recuperada (por ejemplo, con la app vencida) la traiga. Si `Current Location` detiene el atajo, queda el primero, sin ubicación. Es el único que **sobrescribe**; el primero no.

- Si no hay ubicación, deja City, Latitude y Longitude vacíos: el movimiento se guarda igual (AC-10).
- El trigger corre con el **tap**, no con la aprobación: un pago rechazado también crea un movimiento y se borra a mano.

## Yappy (correo)

Automatización personal **Email**: *When I get an email* **sin filtro de remitente** (cualquier remitente), ejecutar inmediatamente y con **"Notificar al ejecutar" desactivado**: el atajo corre con cada correo que llega y el `If` decide cuáles son de Yappy.

```
Repeat with each item in Email
    If Repeat Item → Sender is notificaciones@yappy.com.pa
        Format Date      Current Date, Custom: yyyyMMdd-HHmmss-SSS
        Random Number    entre 1000 y 9999
        Text             [Formatted Date]-[Random Number]  → renombrar: Capture ID
        Format Date      Current Date, ISO 8601, con hora   → renombrar: Fecha ISO
        Dictionary
            v        Number  1
            id       Text    Capture ID
            src      Text    yappy
            at       Text    Fecha ISO
            content  Text    Repeat Item → Content
        Save File        Dictionary → Gastario-Bandeja/yappy-[Capture ID].json (como en tarjeta)
        Append to Text File      ← la acción actual del CSV viejo, solo mientras dure la Fase 7
        Log Yappy Email
            Content    → Repeat Item → Content
            Capture ID → Capture ID
    End If
End Repeat
```

- El `Capture ID` se calcula **dentro** del `Repeat`: dos Yappy del mismo lote llevan IDs distintos.

- **El `If` es el único filtro.** `Email` trae **todos** los correos que llegaron en ese lote. Visto en dispositivo:
  - Con el filtro de remitente en el trigger, si el **primer** correo del lote no es de Yappy el atajo no corre y el Yappy que viene después se pierde. Por eso el trigger no filtra.
  - Sin el `If`, un correo de otro remitente que llega junto con el de Yappy (por ejemplo, el recibo del comercio) entra como movimiento `failed`.
- Si `Sender` incluye el nombre ("Yappy <notificaciones@…>"), usa *contains* con la dirección completa.
- La salida del trigger es `Email`, **no** `Shortcut Input`.
- `Content` entrega el cuerpo en **HTML o texto plano**, según el correo; Gastario lo guarda tal cual y acepta ambos al parsear.
- El `If` filtra solo por remitente: también entran los correos de Yappy Comercial de la cuenta del negocio, que se registran como ingresos ([`INTENT.md`, Decisiones](../INTENT.md#decisiones)).
- Correr el atajo dos veces sobre el mismo correo no duplica: se deduplica por confirmación + dirección.

## Verificación (gate de la Fase 2)

1. Paga algo con Apple Pay **sin abrir Gastario**. Ábrela después: el movimiento está en la lista.
2. Recibe o envía un Yappy: aparece. Si el comercio manda además su recibo por correo, ese recibo **no** aparece, y el Yappy entra aunque el recibo llegue primero.
3. En Atajos, corre la automatización de correo a mano dos veces sobre el mismo correo: un solo movimiento.
4. El CSV viejo tiene las filas nuevas.
5. Cierra Gastario desde el switcher y repite 1: el intent corre igual con la app terminada.

## Prueba de la bandeja (Fase 7c)

Dos atajos manuales que escriben en la bandeja **sin llamar a Gastario**: simulan una captura que Gastario no alcanzó a guardar (AC-35, AC-37, AC-38). No se dejan en ninguna automatización.

**"Prueba bandeja tarjeta":** los pasos de la tarjeta hasta el `Save File`, con valores fijos en lugar de los de Wallet (`merchant` = `Prueba bandeja`, `amount` = `$1.23`, `card` = `Prueba`). Nada después del `Save File`.

**"Prueba bandeja Yappy":** `Get Clipboard` y los pasos del Yappy hasta el `Save File`, con `content` = `Clipboard`. Antes de correrlo, en Mail abre un correo de Yappy, selecciona todo el texto y cópialo.

Para probar:
1. Corre el atajo. En Archivos, el archivo está en `iCloud Drive/Gastario-Bandeja/`.
2. Espera 10 minutos (la gracia) y abre Gastario: aparece el movimiento, en "Sin nota", y llega "Recuperé 1 movimiento…". El archivo pasó a `Procesados/<año-mes>/`.
3. Dos compras iguales (AC-37): corre el de tarjeta dos veces → dos movimientos.
4. Yappy (AC-38): una vez con un Yappy que no está en Gastario (se recupera con todos sus campos) y otra con uno que ya está (no se duplica).

**Con el atajo real (build de Debug):** menú Debug → "Desactivar capturas". Los intents fallan como con la app vencida: el atajo escribe la bandeja y se detiene en la acción de Gastario. Paga algo o recibe un Yappy, reactiva las capturas desde el aviso rojo de la lista y, pasados 10 minutos, vuelve a abrir la app: el movimiento se recupera (AC-35 y AC-38 de punta a punta). En la bitácora la invocación queda con el error "Capturas desactivadas".

En Ajustes → Bandeja de capturas se ve la última revisión; "Revisar ahora" la corre sin esperar a reabrir la app (la gracia sigue).

## Diagnóstico de facturas (spike S1, temporal)

Censo de los correos que **no** son de Yappy, para el [spike S1](../SPEC.md#spike-s1--correos-de-factura-electrónica). No toca Gastario: solo escribe archivos de texto en iCloud Drive. Se quita al cerrar el spike. Los resultados se anotan en [`docs/spikes/invoice-emails.md`](spikes/invoice-emails.md).

En la misma automatización de **Email**, **después** del `End Repeat` del Yappy, agrega un segundo `Repeat`. El trigger no cambia.

```
Repeat with each item in Email                    ← el de Yappy, sin cambios
    …
End Repeat

Repeat with each item in Email                    ← diagnóstico S1
    If Repeat Item → Sender does not contain notificaciones@yappy.com.pa
        Text
            <Date Received> | <Sender> | <Subject> | <Attachments>
        Append to Text File
            Archivo: iCloud Drive/Gastario-Spike/censo.txt
            Crear si no existe, nueva línea
        Text
            <Subject> <Content>
        Change Case → lowercase
        If Updated Text contains "factura"  (Any de: "factura", "cufe", "cafe", "dgi-fep", "comprobante")
            Text
                === <Date Received> | <Sender> | <Subject> | <Attachments>
                <Repeat Item → Content>
            Append to Text File
                Archivo: iCloud Drive/Gastario-Spike/facturas-<Current Date, yyyy-MM-dd>.txt
                Crear si no existe, nueva línea
        End If
    End If
End Repeat
```

- **Va en un segundo `Repeat` y no dentro del de Yappy.** Si algo del diagnóstico falla, el atajo se detiene, pero el Yappy del mismo lote ya se registró en el primero.
- El `If` con varias condiciones se arma con **"Any"** (cualquiera). Si tu versión de Atajos no deja varias condiciones, usa un `If` anidado por palabra, o solo "factura" y "cufe".
- `Change Case` existe porque *contains* puede distinguir mayúsculas: "Factura" y "FACTURA" tienen que entrar.
- **`<Attachments>`:** toca la variable `Repeat Item` y mira si en sus propiedades aparece algo como *Attachments*. Si existe, inclúyela. Si no, escribe `n/a`: esa es la respuesta a S1.4.
- Si `Date Received` no aparece entre las propiedades, usa `Current Date`.
- `censo.txt` tiene remitente y asunto de **todos** tus correos: queda en tu iCloud Drive y no se sube al repo.

**Para comprobar que funciona:** mándate un correo con asunto "Prueba factura" desde otra cuenta. Debe aparecer en `censo.txt` y en `facturas-<hoy>.txt`. Después recibe o envía un Yappy: tiene que entrar a Gastario igual que antes.
