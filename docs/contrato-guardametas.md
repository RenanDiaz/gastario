# Contrato Gastario → Guardametas

**Estado:** propuesto ([C22](../SPEC.md#2-cambios-propuestos-a-intentmd)). Se confirma junto con el lado de Guardametas.

Gastario captura; [Guardametas](https://github.com/RenanDiaz/guardametas) planea y reparte. Este documento fija lo que viaja entre las dos apps. **Gastario es dueño del formato** (lo produce); Guardametas decide qué hace con cada fila y lo escribe en su [`docs/gastario-integration.md`](https://github.com/RenanDiaz/guardametas/blob/main/docs/gastario-integration.md).

## 1. Dirección y transporte

- **Un solo sentido:** Gastario → Guardametas. Guardametas nunca escribe en Gastario, y Gastario no sabe qué se importó.
- **v1 (Guardametas M7):** el CSV de "Exportar ahora" o del auto-export ([Fase 5](../SPEC.md#fase-5--exportar-y-respaldo)), subido a mano en Guardametas. Trae el histórico completo cada vez: la idempotencia la pone la columna `id`.
- **v1.1:** API de importación (§5). Misma fila, otro transporte.

## 2. La fila

Encabezados en la primera fila. UTF-8 sin BOM, CRLF, escape RFC 4180.

| Columna | Formato | Desde | Qué significa para quien importa |
|---|---|---|---|
| `id` | UUID (`uuidString`, mayúsculas) | **C22** | Identidad de la fila. Estable entre exports. Única clave de idempotencia. |
| `occurredAt` | ISO 8601 con offset (`2026-10-04T08:31:00-05:00`) | v1 | Cuándo pasó. La fecha del gasto sale de aquí, en la zona de quien importa. |
| `capturedAt` | igual | v1 | Cuándo lo vio Gastario. Informativo. |
| `source` | `card` \| `yappy` \| `manual` | v1 | De dónde vino. |
| `direction` | `outflow` \| `inflow` | v1 | Salida o entrada. |
| `amount` | decimal con signo, punto, 2 decimales, sin miles (`-3.80`) | v1 | USD. Negativo si `outflow`. Puede ser `0.00` si no se pudo leer. |
| `counterparty` | texto | v1 | Comercio (tarjeta) o persona (Yappy). Puede venir vacío. |
| `cardName` | texto | v1 | Solo tarjeta. |
| `yappyMessage`, `confirmation` | texto | v1 | Solo Yappy. |
| `city`, `latitude`, `longitude` | texto, decimal | v1 | Ubicación de la captura. |
| `note` | texto, puede tener saltos de línea | v1 | En qué fue, escrito por mí. |
| `parseStatus` | `ok` \| `partial` \| `failed` | v1 | Con `partial`/`failed` puede faltar monto o contraparte. |
| `attachmentCount` | entero | v1 | Los adjuntos no viajan. |
| `kind` | ver §3 | Fase 8 | Vacío = por clasificar. |
| `category`, `subcategory` | ver §3 | Fase 8 | Solo con `kind` `expense` o `fixed_expense`. |
| `splitGroupId` | UUID o vacío | Fase 10 | Con valor, la fila es una **parte** de un movimiento dividido: `id` es el de la parte y `splitGroupId` el del movimiento. |

## 3. Valores de clasificación (Fase 8)

Los fija este contrato para que la Fase 8 los use como `rawValue` y Guardametas pueda mapearlos sin adivinar. Son claves estables en inglés, no la etiqueta que muestra la UI: renombrar "Ropa/compras" en pantalla no debe romper la importación. (Guardametas M7 hoy mapea las etiquetas en español; cambia a estas claves.)

- `kind`: `expense`, `fixed_expense`, `debt_payment`, `reimbursable`, `loan`, `passthrough`, `transfer`, `income` ([`INTENT.md`](../INTENT.md#tipo-kind)).
- `category` con `expense`: `groceries` (Supermercado), `dining_out` (Comida fuera), `leisure` (Ocio), `health` (Salud), `shopping` (Ropa/compras), `pets` (Mascotas), `transport` (Transporte), `household_contribution` (Aporte al hogar), `other` (Otros), `projects` (Proyectos), `music` (Música).
- `category` con `fixed_expense`: `utilities` (Servicios), `subscriptions` (Suscripciones), `insurance` (Seguros), `bank_fees` (Cargos bancarios).
- `subcategory` (solo `transport`): `fuel`, `parking`, `plates_and_paperwork`, `maintenance`.

## 4. Reglas de compatibilidad

1. **Se lee por nombre de columna.** Quien importa no depende del orden e ignora columnas que no conoce.
2. **Gastario solo agrega.** Agregar una columna no rompe nada. Quitar o renombrar una columna, o cambiar su formato o su significado, es un cambio incompatible: se acuerda con un PR en cada repo que actualiza este documento y el de Guardametas, y se enlazan entre sí.
3. **Un valor de enum nuevo** (un `source` o un `kind` nuevo) se anuncia aquí. Quien importa trata un valor desconocido como "fila omitida: valor desconocido", nunca rechaza el archivo entero por eso.
4. **`id` manda; lo de antes de C22 se tolera.** Un CSV sin `id` (exportado antes de C22) se sigue aceptando con las claves de respaldo que ya usa Guardametas M7: `confirmation` + `direction` para Yappy, y un hash de `occurredAt` + `amount` + `counterparty` para lo demás. Ese hash cambia si edito el movimiento, así que solo sirve mientras no exista `id`. **Al pasar a `id` no se puede duplicar el histórico:** para una fila con `id` que no conoce, Guardametas busca también su clave de respaldo antes de tratarla como nueva.
5. **Moneda:** todo es USD y no hay columna. Si Gastario algún día maneja otra moneda, agrega `currency`; mientras no exista, se asume USD.

## 5. Lo que puede pasar del lado de Gastario

Quien importa debe contar con esto; qué hace con cada caso lo decide su documento.

- **Ediciones después de exportar.** Monto, contraparte, fecha, nota y clasificación cambian; la fila vuelve con el mismo `id` y otros valores.
- **Borrado.** El movimiento deja de aparecer en el siguiente export. No hay marca de borrado.
- **El archivo crece.** El export es el histórico completo, ordenado del más viejo al más nuevo. Con uso diario pasa de 1 000 filas en pocos meses: quien importa con un tope de filas tiene que quedarse con las **más nuevas**, no con las primeras.
- **Gastos que Guardametas ya conoce por otro camino.** `fixed_expense` (la luz, una suscripción) y `debt_payment` (la cuota de la tarjeta) en Guardametas suelen nacer de un compromiso o de un pago de deuda. Importarlos como gasto suelto los cuenta dos veces.
- **División después de importar (Fase 10).** Un movimiento ya importado con su `id` vuelve como N filas con `id` nuevos y `splitGroupId` igual al `id` viejo. Importarlas sin mirar `splitGroupId` cuenta el gasto dos veces.
- **Privacidad.** El CSV trae ubicación, número de confirmación y mensajes de Yappy de terceros. Quien importa guarda solo lo que usa.

## 6. API v1.1 (borrador)

No se implementa hasta que Guardametas abra la v1.1. Guardametas es dueño del endpoint.

- `POST <base>/api/gastario/v1/movements`, `Authorization: Bearer <token personal>`. El token se crea y se revoca en Guardametas, por usuario, y solo sirve para importar.
- Cuerpo: `{"rows": [ … ]}`, cada fila con las mismas claves de §2 y **los mismos valores en texto que el CSV** (el monto como `"-3.80"`, nunca número JSON). Hasta 500 filas por llamada.
- Respuesta `200`: `{"received": n, "new": n, "existing": n, "rejected": [{"id": "…", "reason": "…"}]}`. Reenviar las mismas filas no duplica nada.
- Lo recibido **no** se vuelve gasto directo: entra a la revisión de importación de Guardametas, igual que un CSV.
- En Gastario: botón manual "Enviar a Guardametas" en Ajustes. Manda lo capturado desde el último envío exitoso menos 7 días (el traslape lo absorbe la idempotencia). URL en Ajustes y token en el Keychain. Nunca corre en el camino de captura ni en segundo plano: un fallo de red no afecta ningún movimiento.
