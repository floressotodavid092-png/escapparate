# 10 · Decisiones pendientes

Prioridad: **P0** bloquea cualquier migración o importación real · **P1** bloquea una etapa del plan · **P2** refinamiento.

## A. Verificaciones que requieren acceso (no son decisiones, son datos faltantes)

| ID | Qué falta | Cómo se resuelve |
|---|---|---|
| V-1 (P0) | Estado real de producción: ¿002 y 003 aplicadas? ¿políticas de `leads`? | Ejecutar `11-inspeccion-supabase-readonly.sql` (bloques 10, 22–24) |
| V-2 (P0) | Definición de `sales`, `campaign_products`, columnas extra de `lead_products`/`products` y de 7 RPC que el frontend usa y no están en el repo | Bloques 02, 03, 09 del script 11; versionar como migración base |
| V-3 (P0) | Cómo escribe Pabbly (credencial, campos, operaciones) | Revisar la cuenta de Pabbly (solo nombres, sin tokens) |
| V-4 (P1) | ¿Alta pública de Auth abierta? | Dashboard de Supabase |
| V-5 (P1) | Bucket `chat-attachments` y sus políticas | Bloque 16 del script 11 |
| V-6 (P1) | Marcador y volumen del lote DEMO | Bloque 21 + lista de IDs que provea el usuario |
| V-7 (P2) | Capacidades reales de Vambe, TRAZ, Meta, correo (historial, webhooks, límites) | Documentación oficial de cada proveedor |

## B. Decisiones de negocio

| ID | Pregunta | Recomendación | Pri. |
|---|---|---|---|
| D-01 | ¿Estructura de tenencia: organización → proyecto, con rol por proyecto? | Sí (`organizations`, `projects`, `project_members`) | P0 |
| D-02 | Rol por defecto de un usuario que existe en `empleados` sin membresía | **Sin acceso** hasta que se le asigne rol y proyecto (corrige D-2) | P0 |
| D-03 | ¿Aprobar 003 (o sucesor) para quitar el acceso total de usuarios autenticados a `leads`? | Sí, en staging primero; antes de cualquier importación real | P0 |
| D-04 | Defecto D-1: `interactions.empleado_id NOT NULL` vs. leads sin responsable | Preferido: `ALTER … DROP NOT NULL` (relaja una restricción; **no** pierde datos) y `actor` nulable; alternativa: no registrar bitácora en prospectos sin responsable | P0 |
| D-05 | ¿`leads` queda como "cliente/prospecto legado" y `opportunities` como nueva fuente de verdad, con `lead_products` en compatibilidad? | Sí | P0 |
| D-06 | Responsable por oportunidad: tabla `opportunity_assignments` y significado de `leads.empleado_id` (¿closer, SDR o "responsable de cartera" explícito?) | Tabla nueva; `leads.empleado_id` = responsable de cartera, actualizado solo por RPC | P0 |
| D-07 | Prioridad de responsables en importación | Gana el existente; el del archivo = conflicto anotado | P0 |
| D-08 | ¿Toques en tabla propia (`opportunity_touches`) o ampliar `interactions`? | Tabla propia + vista de línea de tiempo | P1 |
| D-09 | Mapeo Excel ↔ etapas técnicas y `outcome` (06 §1.3) | Aprobar la tabla propuesta | P1 |
| D-10 | Temperatura: ¿derivada con override, o siempre manual? ¿qué hacer con las 4 manuales contradictorias? | Derivada + override con motivo; importar manuales como override | P1 |
| D-11 | Significado de "Confirmado en base" (contrato) y de "Por agendar" (reunión) | Confirmar con el equipo comercial | P1 |
| D-12 | ¿Existe el "responsable operativo"? ¿en qué etapa interviene? | Mantener rol modelado; activarlo cuando se defina | P1 |
| D-13 | `Anticipo` → `Anticipo recibido`; `Por confirmar` en medio/respuesta de toques | Aprobar mapeos; "Por confirmar" se conserva como `unconfirmed` | P1 |
| D-14 | Tratamiento de IDs repetidos (`CRM-0604`) y 8 empresas repetidas | Importar ambos, marcar candidatos; revisión humana | P1 |
| D-15 | Zona horaria para fechas sin hora y año de las semanas M–P | Zona de la organización; año = año de la hoja/lote | P1 |
| D-16 | Teléfonos: país por defecto para E.164 | Definir; mientras tanto conservar valor original | P1 |
| D-17 | Columnas semanales (M–P): ¿se conservan? | Staging solamente | P2 |
| D-18 | Catálogos: sectores, motivos de pérdida, próxima acción, stands | Catálogo por proyecto, semilla desde valores observados | P2 |
| D-19 | Lotes del Excel (definiciones contradictorias) | Conservar etiqueta literal; definir catálogo después | P2 |
| D-20 | Nuevo rol **Practicante**: alcance exacto | Propuesta en 05 | P1 |
| D-21 | Rol Operador de integraciones: acceso a metadatos solo | Propuesta en 05 | P1 |
| D-22 | Responsable de origen de Vambe – Foro ESG: Hannia | Registrar como etiqueta; no crear usuario; confirmar si es "origen" o "responsable operativo" | P1 |
| D-23 | Coordinación Vambe/n8n: ¿quién responde por defecto? | Un solo bot por conexión; humano siempre prioritario | P1 |
| D-24 | Traspaso de leads por el vendedor dueño (D-4) | Limitar a miembros del proyecto con motivo | P1 |
| D-25 | Retención de payloads de `external_events` | 90 días con redacción de PII | P2 |
| D-26 | Eliminación del filtro "oportunidad comercial" del listado | Aprobado en el encargo; ejecutar en la fase de implementación del frontend, no ahora | P2 |
| D-27 | Importes del Excel: ¿`AA` en USD sin impuestos es proyección salvo base "Importe pactado"? | Sí | P1 |
| D-28 | `.env` versionado: ignorar en git | Sí (solo clave publicable; sin rotación necesaria si no hubo otras claves) | P2 |
| D-29 | Borrado físico vs archivado del lote DEMO | Archivado lógico; borrado físico solo con autorización específica | P1 |
| D-30 | ¿Se amplía `channels.code` (llamada, reunión, LinkedIn, formulario web)? | No: usar catálogo separado `touch_media` | P2 |

## C. Aprobaciones que se solicitan **después** de esta fase (no se ejecutan ahora)

1. Aplicar migraciones en **staging** (etapas 3–10 del plan).
2. Cambios que modifican comportamiento actual: D-02, D-03, D-04, D-24.
3. Importación controlada con datos reales (etapa 11).
4. Limpieza del lote DEMO (etapa 12).
5. Transferencia administrativa (etapa 13).
