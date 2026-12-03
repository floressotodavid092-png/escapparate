# 09 · Plan de migración y pruebas

> **Nada de esto se ejecuta en esta fase.** Las migraciones se describen como propuestas; los archivos SQL no se generan hasta la aprobación de los puntos de 10-decisiones-pendientes.

## 1. Principios
1. **Aditivo**: `CREATE … IF NOT EXISTS`, `ADD COLUMN … NULL`. Sin `DROP`, `TRUNCATE`, `DELETE`, `RENAME`, `ALTER TYPE`, `DISABLE RLS`. Las excepciones (cambiar `NOT NULL`, la UNIQUE global de identidades) son ítems individuales con aprobación.
2. **Nada en producción sin ensayo** en un entorno aislado restaurado desde backup.
3. **Una migración = un riesgo** (cada una con su verificación y su reversión).
4. **Pabbly intacto** hasta pruebas propias.
5. **Compatibilidad**: el frontend actual funciona con cada etapa (modo `legacy` existente y columnas nulables).

## 2. Etapas

| Etapa | Contenido | Entrada | Salida / criterio |
|---|---|---|---|
| **0. Inspección** | Ejecutar `11-inspeccion-supabase-readonly.sql`; registrar fuera de Git | Acceso admin SQL Editor | Informe real: ¿002/003 aplicadas?, políticas de leads, rol de Pabbly, bucket, `sales`/RPC faltantes (secciones 22–24) |
| **1. Respaldo verificado** | Backup/PITR vigente + `pg_dump` de `public` y `auth.users` (sin imprimir); **restauración de prueba** en proyecto aislado | Etapa 0 | Conteos de tablas coinciden con origen; restauración probada |
| **2. Entorno aislado** | Proyecto Supabase de staging (o rama) restaurado; claves distintas; Pabbly **no** conectado | Etapa 1 | Aislado de producción; sin webhooks activos |
| **3. Reconciliar repo ↔ remoto** | Si existen objetos remotos sin migración local (`sales`, `crm_import_leads`…), extraer su DDL y versionarlo como migración de línea base | Etapa 0 | Repo = estado real; nada nuevo se crea sobre supuestos |
| **4. Seguridad base** | (a) Aplicar 003 revisado (o sucesor con organización) en staging; (b) `ALTER DEFAULT PRIVILEGES`; (c) corrección D-1 (`empleado_id` nulo); (d) política de rol por defecto (D-2) | 3 | Pruebas P-1…P-8 en verde |
| **5. Tenencia** | `organizations`, `projects`, `project_members` + columnas nulables `organization_id/project_id` en tablas de negocio; organización "ESCAPPARATE" y proyecto "Foro ESG" ficticios en staging; backfill **solo** de metadatos | 4 | Datos existentes con organización por defecto; RLS de aislamiento activa |
| **6. Núcleo comercial** | `prospect_companies`, `contacts`, `contact_points`, `opportunities`, `opportunity_assignments`, `opportunity_products`; vista de compatibilidad `lead_products` | 5 | Listado actual sin cambios visibles; `crm_assign_lead` sigue funcionando |
| **7. Journey y seguimiento** | `journeys`, `journey_stages` (journey Foro ESG como dato), `opportunity_stage_history`, `opportunity_touches`, `opportunity_alerts`, `opportunity_milestones`, vista `v_opportunity_timeline` | 6 | Expediente cronológico reproduce el actual + toques |
| **8. Dinero** | `opportunity_valuations`, `contracts`, `contract_amounts`, `payments`, `stand_commitments`; `sales.opportunity_id` | 6 | Cuatro conceptos separados; dashboard sin mezclar |
| **9. Importación** | `import_*`; RPC `crm_import_analyze/preview/commit`; perfil "CRM Maestro ESG" | 6–8 | Importación de **datos ficticios** idempotente y reintentable |
| **10. Integraciones** | `integration_connections`, `conversation_control`, ampliar `external_events` (+lease); `external_identities` | 4 | Pruebas con eventos simulados; sin conectar proveedores reales |
| **11. Importación controlada** | Subconjunto real (p. ej. 20 filas) con aprobación; luego lote completo | 9 + 10 | Conciliación 100 %; sin cruces entre organizaciones |
| **12. Limpieza selectiva DEMO** | Ver §4 | 11 | Solo registros marcados DEMO archivados |
| **13. Transferencia administrativa** | Ver §6 | 12 | Documento firmado; fuera de alcance de esta fase |

Cada migración incluirá: script *up*, verificación solo-lectura (estilo 004), y reversión documentada. Las reversiones de objetos nuevos requieren `DROP` y, por tanto, **autorización separada** en ventana definida (patrón ya usado en `README-EJECUCION.md`).

## 3. Preservación de Pabbly
1. Inventario (solo nombres de campos y tipo de credencial): ¿`service_role` o JWT de empleado?
2. Prueba en staging **antes y después** de cada etapa 4–6: alta y actualización de un lead ficticio con el mismo contrato (`name, company, email, source, classification, empleado_id, last_contact, call_notes, notes`).
3. Condiciones: no añadir `NOT NULL`, `UNIQUE`, `CHECK` ni triggers que puedan fallar en `leads`; el trigger de clasificación se prueba con lead sin responsable (D-1).
4. Nuevas columnas de `leads` nulables y con default seguro.
5. Retiro de Pabbly: solo con decisión explícita (10).

## 4. Datos ficticios y lote DEMO
- El repo **no contiene un marcador de datos DEMO**; el lote debe identificarse con las consultas 21 de `11-…sql`. Propuesta: columna `data_origin` (`demo|import|real`) en `leads`/`opportunities`, rellenada en un backfill **sólo tras aprobación** con criterio explícito (p. ej. lista de IDs entregada por el usuario).
- **Limpieza selectiva** = archivado lógico (`archived_at`, `data_origin='demo'`), jamás `DELETE` masivo. Si se exige borrado físico: procedimiento aparte con lista de IDs, respaldo previo y autorización específica.
- No se elimina ningún dato DEMO en esta fase.
- Datos ficticios para pruebas: generados con un script reproducible (semilla), con dominios `example.com` y teléfonos de rango de ficción; **nunca** derivados del Excel real.

## 5. Pruebas

### 5.1 Permisos y aislamiento
| ID | Prueba | Resultado esperado |
|---|---|---|
| P-1 | `anon` consulta cualquier tabla/RPC del CRM | Denegado |
| P-2 | Vendedor A lee cartera de vendedor B | 0 filas |
| P-3 | Usuario de organización 1 consulta organización 2 | 0 filas (tablas, Realtime, Storage) |
| P-4 | Vendedor ve prospecto disponible | Sin correo/teléfono/notas |
| P-5 | Practicante intenta ver importes, exportar, cerrar ganada/perdida | Denegado |
| P-6 | Usuario recién registrado en `empleados` sin membresía | Sin acceso |
| P-7 | `UPDATE/DELETE/TRUNCATE` sobre `interactions`, `opportunity_touches`, `audit_log` | Error |
| P-8 | `service_role` usado desde navegador | Imposible (clave no presente en bundle; revisión de `dist`) |
| P-9 | Dos supervisores reclaman/asignan el mismo prospecto simultáneamente | Uno gana; el otro recibe `lead_not_available` |
| P-10 | Asignar por cantidad abierta con 3 páginas | La cantidad total se respeta, independiente de la paginación |

### 5.2 Importación
| ID | Prueba |
|---|---|
| I-1 | Mismo archivo dos veces ⇒ 0 creados, N omitidos (idempotencia) |
| I-2 | Corte a mitad de lote y reintento ⇒ totales consistentes |
| I-3 | Archivo con encabezado desplazado y columnas renombradas ⇒ perfil detectado o propuesta automática |
| I-4 | Archivo con empresas de dos organizaciones ⇒ bloqueo |
| I-5 | Responsable con nombre ambiguo ⇒ sin asignar; no crea usuario |
| I-6 | Fechas no válidas ⇒ NULL + incidencia; nunca inventadas |
| I-7 | Toques 1…7 ⇒ 7 filas; toque 8 en archivo futuro ⇒ admitido |
| I-8 | Importes Excel ⇒ `referencia` vs `pactado` según base |
| I-9 | Campos desconocidos ⇒ solo en staging restringido |
| I-10 | Vista previa paginada muestra todas las filas |

### 5.3 Reglas comerciales
Temperatura derivada; alerta automática/manual; toque completo; contacto humano efectivo vs IA; journey Foro ESG como configuración; separación proyectado/pactado/venta/pago.

### 5.4 Regresión de interfaz
Recorrido manual de todas las funciones V1.0 (06 §1): chat, expediente, asignación, filtros, importación, dashboard, claro/oscuro, responsive. Resultado esperado: sin diferencia visible.

## 6. Conciliación
Tras cada importación: filas leídas = creadas + actualizadas + omitidas + conflictos + errores; por clave de origen; totales por etapa, por SDR y por importes contra el Excel (cifras de 02: 616/608/628, etc.). Los conteos del dashboard del Excel con `#REF!` **no** se usan como referencia.

## 7. Plan de reversión
| Nivel | Acción | Autorización |
|---|---|---|
| 1 | No desplegar el frontend nuevo / feature flag | Ninguna |
| 2 | Desactivar RPC nuevas (`REVOKE EXECUTE`) | Aprobación |
| 3 | Restaurar políticas anteriores (bloques de reversión de 003) | Aprobación |
| 4 | Archivar lotes importados (`archived_at`) | Aprobación |
| 5 | `DROP` de objetos **nuevos** vacíos o respaldados | Autorización separada y ventana |
| 6 | Restauración desde backup | Responsable de plataforma |

## 8. Transferencia administrativa a la organización empresarial
**No se ejecuta ahora.** Pasos futuros (a aprobar): inventario de accesos; alta de administradores corporativos; rotación de claves (anon/publishable, service_role, JWT secret si procede); transferencia de propiedad del proyecto Supabase; migración de secretos de n8n/Pabbly; confirmación de DPA/ubicación de datos; baja de accesos personales; documentación de operación. No se transfiere proyecto, credenciales ni propiedad en esta fase.

## 9. Criterios de salida de la Fase 02 (implementación)
Informe 11 revisado; decisiones P0 resueltas (10); backup restaurado y verificado; staging operativo; plan de pruebas aceptado.
