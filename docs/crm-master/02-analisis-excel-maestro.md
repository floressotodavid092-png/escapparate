# 02 · Análisis del Excel maestro

Archivo: `Nuevo CRM_Maestro_ESG_Consolidado.xlsm` (leído como paquete OOXML con `zipfile`; **no se abrió Excel ni se ejecutó ninguna macro**).
No se copian al repositorio nombres de personas, correos ni teléfonos; solo conteos, catálogos y patrones.

## 1. Estructura del libro

| Hoja | Contenido | Hallazgo |
|---|---|---|
| **CRM Maestro** | `Tabla_1`, rango **A5:CE633**, 83 columnas, filas 6–633 = **628** filas de datos, con autofiltro. Fila 3 = leyenda, fila 4 = bloques combinados | Coincide con la referencia inicial |
| **Tabla dinámica 1** | Rango A1:G16; origen `CRM Maestro!A5:CE633` | Filas = *Estatus comercial*; columnas = *SDR*; valor = `COUNTA de Empresa` |
| **Dashboard Comercial** | KPI, 4 secciones, gráfico (temperatura A13:B16) | Fórmulas sobre `$6:$1000`; ver §7 |

- **No hay `vbaProject.bin`**: aunque la extensión es `.xlsm`, el libro **no contiene macros**. No hay lógica oculta fuera de fórmulas y validaciones.
- Bloques (fila 4): Perfil, contactos y origen (A–K) · Journey y alertas (L–X) · Venta, contratos y stands (Y–AJ) · Seguimiento y control (AK–AR) · Historial siete toques (AS–CA) · Hitos sin toque (CB–CE).
- Una fila = una oportunidad (leyenda A3).

## 2. Cifras comprobadas

| Métrica | Valor |
|---|---|
| Filas de datos | 628 |
| Filas con empresa | **616** (12 filas con fórmulas pero sin empresa ni otros datos) |
| Empresas distintas (literal) | 610 |
| Empresas distintas (trim + espacios + mayúsculas) | **608** → 8 nombres repetidos, máx. 2 filas |
| ID registro | formato `CRM-NNNN` en 628 filas; **627 distintos: 1 ID repetido** |
| Con correo | 559 (5 con varios correos; 3 tokens con formato inválido) |
| Con teléfono | 89 (11 almacenados como número flotante) |
| Con contacto principal / tomador de decisión | 110 / 25 |
| Con SDR | 183 (433 sin SDR en 616) · con Closer: **1** |
| Toques con algún dato | 150 (108 completos = medio + respuesta) |

## 3. Bloques

### 3.1 Perfil, contactos y origen (A–K)
- Sector: 49 valores, sin validación; "A&B+FARMA" (189), "CERTIFICACIÓN" (141), "GREMIALES" (47)…; 14 "Por clasificar". Variantes mixtas ("CONTABLES / CERTIFICACIÓN").
- Motivador ESG (D): 40 valores que mezclan catálogo (Ambiental 15, Gobernanza 3, Social 2) y texto libre largo.
- Lote (I): 98 valores. **Dos listas de validación contradictorias** (celda I6 vs I7:I633) con descripciones de lote distintas. Los datos usan la lista de I7:I633 (Lote 1 = 91, Lote 2 = 7). 530 filas sin lote.
- SDR (J) y Closer (K) comparten la lista `{4 personas, Otro, Hannia}`: la validación **permite Closer = cualquier SDR** y no distingue roles. SDR y closer son roles distintos; en el único caso con closer coincide con SDR.
- Correos compartidos: 23 correos aparecen en más de una fila; **17 entre empresas distintas** (posibles contactos multiempresa, gremiales, buzones genéricos). **No son duplicados definitivos.**

### 3.2 Journey y alertas (L–X)
- **Estatus (L)**: lista válida de 15; observados 12:

| Estatus | n |
|---|---|
| Prospecto nuevo | 488 |
| En prospección | 54 |
| Contactado | 48 |
| Reunión closer | 8 |
| Interesado / calificado | 5 |
| Con respuesta | 4 |
| Contrato enviado | 3 |
| Propuesta enviada | 2 |
| Pagado / Pago parcial / Contrato firmado / Desestimado por varios | 1 c/u |

  Sin observaciones: Negociación, Aceptado, Desestimado sin respuesta. Las fórmulas comparan con el literal `"Desestimado"`, **que no existe en el catálogo** (el catálogo tiene "Desestimado por varios" y "Desestimado sin respuesta"); el Dashboard lista "Desestimado" (0).
- **Semanas M–P** (02–08, 09–15, 16–22, 23–29 Nov): solo P tiene datos (38 marcas "x"/"X" y una fecha serial). La validación de M:O, P exige fecha → contradice el uso "x".
- **Temperatura (Q)**: ver defecto F-1.
- **Próxima acción (R)**: 121 valores, 23 variantes del mismo concepto ("2do toque", "2o Toque", "2 toque", "2o. Toque", "2 do toque"…) más frases libres.
- **Fecha próxima acción (S)**: 87 fechas, 10 textos inválidos (p. ej. con barras mal escritas, "ASAP", "espera de respuesta"); 26 acciones sin fecha; 2 fechas sin acción.
- **Alertas (T, X)**: ver §5.

### 3.3 Venta, contratos y stands (Y–AJ)
- Interés comercial (Y): 28 filas; Por definir 14, Oro 4, Bronce 4, Platino 3, Plata 2, Recarga de agua 1. La validación trae "**Diamanate**" (typo) y "Recarga eléctrica".
- Unidades (Z): siempre 1.
- **Importe (AA)**: 11 importes, 1 460–11 600 USD, suma 77 580. La **Base (AB)** dice: *Importe pactado* (1), *Referencia de catálogo* (10), *Sin valorar* (18). Es decir, solo 1 de 11 importes está realmente pactado; el dashboard etiqueta la suma como "PROYECCIÓN" y la celda "PACTADO USD" es `#REF!`.
- Contrato (AC): Sin enviar 15, Confirmado en base 6, Firmado 3, Enviado 3, Borrador 1.
- Pago (AD): Por confirmar 26, Pagado 1, "Anticipo" 1. **Fuera de catálogo**: la lista válida es *Sin Pago, Pendiente, Por confirmar, Anticipo recibido, Pago Parcial, Pagado*; "Anticipo" no está.
- Stand (AE): 3x3 (7), 6x3 (4), 9x3 (2), Sin stand (1); módulos (AF) 0–3; números (AG): 2 filas. 2 filas con stand y sin módulos.
- Reunión closer (AH–AJ): fecha y resultado vacíos; AI = "Por agendar" (10). **8 oportunidades en "Reunión closer" sin closer asignado.**

### 3.4 Seguimiento y control (AK–AR)
- Descarte/rebote (AK): valor constante "Sin decisión" (598). Motivo pérdida (AL): vacío.
- AM–AP: derivadas (ver §5).
- Ingreso al CRM (AQ): 30 fechas (2 valores distintos).
- **Control/validación (AR)**: 603 valores con 16 patrones. Conservan el origen histórico: "Estatus Congelador original: …" (No contactado 485, En cadencia 60…), "Etapa Comal original: N. …" (≈28 filas con etapas 1–5), "Contacto(s) con criterio de asociación por validar" (≥ 58; hay patrones truncados en la muestra), "Oportunidad Comal sin ID prospecto vinculado" (4), "fuente: FALTA ETAPA" (1). Esto indica una **consolidación previa de dos sistemas (Congelador y Comal)**; la asociación empresa↔contacto en ≥ 58 filas está pendiente de validar.

### 3.5 Historial de siete toques (AS–CA)
Bloques de 5 columnas: Fecha · Medio · Respuesta · Estatus · Nota.

| Toque | Fecha | Medio | Respuesta | Estatus | Nota |
|---|---|---|---|---|---|
| 1 | 57 | 81 | 80 | 0 | 0 |
| 2 | 45 | 49 | 26 | 0 | 0 |
| 3 | 18 | 18 | 2 | 0 | 0 |
| 4 | 2 | 2 | 0 | 0 | 0 |
| 5–7 | 0 | 0 | 0 | 0 | 0 |

- *Estatus* y *Nota* están **vacíos en las 7 posiciones**: hoy no hay notas históricas ni estatus por toque.
- Medios observados: Correo, Por confirmar, Reunión, WhatsApp, LinkedIn, Llamada, Otro. "**Por confirmar**" (22) no está en la validación de medios.
- Respuestas observadas (sin validación en el Excel): *Sin respuesta registrada* (84), *Interés / conversación* (22), *Respuesta sin calificar* (1), *Por confirmar* (1).
- 28 toques con medio o respuesta **sin fecha**; 42 con medio y sin respuesta (incompletos); 2 filas con fechas no cronológicas.
- **Definición de toque completo (respetada):** `Medio` y `Respuesta` no vacíos. Observación crítica: "Sin respuesta registrada" cuenta como respuesta registrada, por lo que "completo" **no significa que el prospecto respondiera**.
- Hay 11 oportunidades **sin SDR pero con toques**: no se debe deducir que un prospecto sin SDR nunca fue contactado.

### 3.6 Hitos sin toque (CB–CE)
Fecha, Estatus, Medio, Nota: vacíos en las 628 filas. El Excel admite un solo hito por fila.

## 4. Validaciones de datos (14) y formato condicional (3)

| Rango | Tipo | Catálogo / regla | Observación |
|---|---|---|---|
| L | lista (15) | Journey | Contiene dos "Desestimado…" ≠ literal usado en fórmulas |
| AV, BA, BF, BK, BP, BU, BZ | lista (14) | Estatus por toque | Catálogo recortado ("Desestimado" único); columnas vacías |
| Q | lista | Congelador, Frío, Tibio, Comal | Columna calculada con fórmula; validación irrelevante |
| W | lista | Pendiente, Resuelta | — |
| X | lista | EN TIEMPO, SIN FECHA, VENCIDA | Incompleta: la fórmula produce también HOY, MANUAL * |
| Y | lista | Diamanate*, Oro, Plata, Platino, Bronce, Por definir, Recarga de agua, Recarga eléctrica | *typo |
| AC | lista (6) | Contrato | — |
| AD | lista (6) | Pago | "Anticipo" y datos no encajan |
| AT, AY, BD, BI, BN, BS, BX | lista (7) | Medio | Falta "Por confirmar" |
| J:K | lista | SDR/Closer | Mismo catálogo para ambos roles |
| I6 / I7:I633 | lista | Lote | **Contradictorias** |
| M:O, AH, AN, AQ, AS, AX, BC, BH, BM, BR, BW, CB | custom | fecha vía `DATEVALUE`/`CELL("format")` | Frágil y dependiente de configuración regional; se aplica también a columnas calculadas (AN, S) |
| AA | custom | numérico y no-fecha | — |

Formato condicional: solo colorea X por texto (EN TIEMPO, VENCIDA, SIN FECHA); no cubre HOY ni MANUAL *.

## 5. Fórmulas y hallazgos de integridad

| ID | Hallazgo | Evidencia | Impacto |
|---|---|---|---|
| **F-1** | **Temperatura (Q) rota**: la fórmula tiene un paréntesis de cierre de más (6 `(` vs 7 `)`) y evalúa la **columna O (semana 16–22 Nov)** en lugar de **L (Estatus)** | 604 celdas con valor almacenado `#ERROR!`; solo 24 valores manuales | La regla "temperatura según journey" no está operativa. Dashboard: Congelador 2, Frío 20, Tibio 2, Comal 0 |
| F-2 | Temperaturas manuales contradicen la regla documentada | "Interesado/calificado" marcado Frío (2) o Tibio (2); "Prospecto nuevo" marcado Frío (1) | Requiere decidir si la temperatura es derivada o editable |
| **F-3** | Fórmulas con `#REF!` en 2 filas (609, 614) para T, X, AM, AN, AO, AP | `IF(#REF!="",…)` | `SUM(AM)` del dashboard da `#REF!` (B50, C43); J6 "PACTADO USD" = `SUM(#REF!)` |
| F-4 | `Desestimado` literal inexistente | fórmulas T, X, Q, AM | Las desestimadas reales ("Desestimado por varios") sí generan alerta |
| F-5 | Alerta automática (T): regla = sin fecha → SIN FECHA; < hoy → VENCIDA; = hoy → HOY; resto EN TIEMPO. **Oculta** si hay alerta manual pendiente. Con `TODAY()` volátil | 518 SIN FECHA (84 %), 41 VENCIDA, 3 HOY | La mayoría de las alertas es "sin fecha" por falta de planificación, no por incumplimiento |
| F-6 | Alerta vigente (X) = manual (MANUAL SIN FECHA / VENCIDA / HOY / PENDIENTE) si hay motivo y estado Pendiente; si no, T | — | Validación Excel no incluye HOY ni MANUAL * |
| F-7 | Toques completos (AM): suma de 7 pares (Medio≠"" y Respuesta≠"") | — | Límite fijo de 7 |
| F-8 | Fecha último toque / Última vía / Última respuesta: cascada del toque 7 al 1, tomando el **último toque completo** | — | Un toque con medio pero sin respuesta se ignora |
| F-9 | Valores atípicos de fecha: toque 2 con fecha 2016-11 (1) y un valor 2027-11 (toque 2 y último toque) | — | Probables errores de captura; no corregir sin confirmación |
| F-10 | ID duplicado (`CRM-0604`) | — | Una de las dos filas puede ser otra oportunidad con ID mal asignado |
| F-11 | Importe sin base "Importe pactado" en 10 de 11 casos | AA/AB | Riesgo de contar proyecciones como ventas |
| F-12 | Reunión closer sin closer (8), closer sin fecha de reunión (1), estado avanzado (contrato/pago) sin importe pactado (1) | — | Datos incompletos, no errores |
| F-13 | 26 oportunidades "Contactado/Con respuesta" sin ningún toque completo; 1 "Prospecto nuevo" con toque completo | — | El estatus manual no refleja el historial |

## 6. Posibles duplicados (no confirmados)

| Tipo | Cantidad | Tratamiento |
|---|---|---|
| ID de registro repetido | 1 | Conservar ambas en staging; marcar conflicto |
| Empresa repetida (normalizada) | 8 nombres (16 filas) | Candidatos; pueden ser sedes/áreas/oportunidades distintas |
| Correo en más de una fila | 23 | 17 cruzan empresas: contacto compartido, no duplicado |
| "Contacto con criterio de asociación por validar" | ≥ 58 | Pendiente de validación humana |
| "Oportunidad Comal sin ID prospecto" | 4 | Pendiente |

## 7. Dashboard Comercial (hoja 3)

| Bloque | Cálculo | Estado |
|---|---|---|
| Oportunidades (A6) | `COUNTIF(B6:B1000,"<>")` = 616 | Correcto |
| Contratos firmados (D6) | `COUNTIF(AC,"Firmado")` = 3 | Correcto |
| Proyección USD (G6) | `SUM(AA)` = 77 580 | Mezcla referencias con pactados (F-11) |
| Pactado USD (J6) | `SUM(#REF!)` | **Roto** |
| Alertas vencidas (M6) | `COUNTIF(X,"*VENCIDA*")` = 41 | Incluye manuales vencidas |
| Temperatura | `COUNTIF(Q, …)` | Afectada por F-1 |
| Journey | `COUNTIF(L, …)` por 14 estatus | Omite "Desestimado por…" |
| Colaboradores (SDR) | oportunidades, toques, proyección, pagados por SDR; "Sin SDR asignado" = 433; closer vinculado = 1 | `C43` y `B50` = `#REF!` (F-3) |
| Alertas | `COUNTIF` por tipo de alerta | — |

Rangos hasta fila 1000: tolera crecimiento a 995 filas.

## 8. Reglas documentadas vs. fórmulas reales

| Regla documentada | Fórmula/dato real | ¿Coinciden? |
|---|---|---|
| Temperatura derivada del journey (Congelador→Frío→Tibio→Comal) | Fórmula intenta mapear Prospecto nuevo/En prospección→Congelador; Contactado→Frío; Con respuesta→Tibio; resto→Comal, pero usa la columna O y tiene error de sintaxis | **No** |
| Toque completo = medio + respuesta | AM cuenta pares no vacíos | Sí |
| Alerta manual prioritaria sobre automática | X lo implementa | Sí (sin datos) |
| "Pactado" separa de proyectado | AB lo sugiere; Dashboard no lo aplica | **No** |
| SDR y closer son roles distintos | Validación y listas idénticas | **No** en datos |
| Journey de 15 estados | Fórmulas esperan "Desestimado" | **No** |

## 9. Calidad de datos – resumen de riesgos de importación

1. Contactos y teléfonos poco poblados (teléfono 14 %) → deduplicación por correo, no por teléfono.
2. Las 18 "Por confirmar" en medio indican toques sin confirmar: importar como `unconfirmed`, no como correo/llamada.
3. Fechas con año ausente en cabeceras semanales.
4. Texto libre en columnas de catálogo (D, R, S).
5. Las columnas Estatus y Nota por toque y los hitos están vacíos: el modelo debe estar listo, no hay datos que migrar.

## 10. Qué no se hizo
No se recalcularon fórmulas (los valores almacenados son los de Excel); no se abrió el archivo `…-CRM MAESTRO NUEVO.xlsm` ni `CRM_ESG_Demo_…xlsx` (son otros archivos, no solicitados).

