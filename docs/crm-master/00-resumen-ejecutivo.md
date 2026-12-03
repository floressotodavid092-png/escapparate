# 00 · Resumen ejecutivo — Fase 01: auditoría y mapa maestro de datos

**Alcance:** análisis de lectura. No se ejecutó SQL, no se tocó Supabase, no se importó información, no se eliminó el lote DEMO, no se modificó el frontend, no se ejecutaron macros y no se usaron agentes adicionales.

## 1. Documentos generados (`docs/crm-master/`)

| Doc | Contenido |
|---|---|
| 01 | Inventario Supabase actual (evidencia repo vs. remoto no verificado), defectos D-1…D-12 |
| 02 | Análisis completo de las 3 hojas del Excel maestro |
| 03 | Matriz de homologación de las **83 columnas** (CSV, 83 filas verificadas) |
| 04 | Modelo relacional AS-IS y TO-BE (Mermaid), decisión por entidad |
| 05 | Matriz CRUD por rol, RLS y revisión de seguridad |
| 06 | Reglas comerciales |
| 07 | Contrato interfaz ↔ datos e importación inteligente |
| 08 | Arquitectura de integraciones |
| 09 | Plan de migración, pruebas y reversión |
| 10 | Decisiones pendientes |
| 11 | Script SQL de inspección **solo lectura** para ejecución manual |

## 2. Qué se pudo y qué no se pudo comprobar

- **Comprobado:** contenido íntegro del Excel (cifras de referencia confirmadas: `Tabla_1` A5:CE633, 83 columnas, 628 filas, 616 con empresa, 608 empresas distintas normalizadas); migraciones y documentos locales; uso de tablas y RPC por el frontend.
- **No comprobado:** el esquema remoto. No hay acceso de solo lectura en esta sesión. **El repo no representa producción:** el frontend usa `sales`, `campaign_products`, columnas extra de `lead_products`/`products` y 7 RPC que ningún `.sql` local define. Se entrega el script 11 para cerrar la brecha.

## 3. Hallazgos críticos

1. **Seguridad de `leads`:** si 003 no está aplicada, cualquier usuario autenticado lee y edita todos los leads. Además, estar en `empleados` equivale a rol vendedor, y el registro público inserta ahí (D-2).
2. **Sin multiempresa:** ninguna tabla tiene organización/proyecto; admin/supervisor ven todo; identidades externas únicas globalmente (D-3, D-8).
3. **Defecto D-1:** `interactions.empleado_id NOT NULL` hace fallar la bitácora (y el trigger de clasificación, también para Pabbly) en leads sin responsable.
4. **El modelo actual no cabe el Excel:** `leads` mezcla persona/empresa/oportunidad; `lead_products` no admite journey, contrato, stands ni toques; un único `empleado_id` no distingue SDR/closer; no existe tabla de pagos.
5. **Excel — defectos de fórmula:** *Temperatura* (604 celdas `#ERROR!`: paréntesis sobrante y referencia a la columna de semana O en lugar de Estatus); 2 filas con `#REF!` que rompen la suma de toques y el KPI "PACTADO USD"; las fórmulas usan el literal "Desestimado" inexistente en el catálogo.
6. **Excel — importes:** solo 1 de 11 importes tiene base "Importe pactado"; 10 son referencias de catálogo. Hay que separar proyectado, pactado, venta y pago.
7. **Excel — calidad:** 84 % sin fecha de próxima acción; 433 oportunidades sin SDR (11 de ellas con toques: no implica "no contactado"); 1 ID repetido; 8 empresas repetidas (candidatas, no duplicados); 17 correos compartidos entre empresas; Estatus y Nota por toque y los hitos están vacíos en las 628 filas; "Por confirmar" y "Anticipo" fuera de catálogo; validaciones contradictorias (Lote) y SDR/Closer con el mismo catálogo.
8. **El archivo `.xlsm` no contiene macros** (sin `vbaProject.bin`).
9. **Storage/adjuntos:** convención de rutas y políticas sin definir (riesgo de exposición cruzada).
10. **Evidencia de la UI:** el chat del repo es de dos paneles y el envío está desactivado; el resto de la línea base V1.0 solicitada no está completa en el repo (07).

## 4. Propuesta (resumen)

Arquitectura incremental: conservar `leads` y `empleados` (y a Pabbly); añadir `organizations/projects/project_members`, `prospect_companies/contacts/contact_points`, `opportunities` con `opportunity_assignments` (SDR/closer/operativo), journeys configurables, historial de etapas, `opportunity_touches` (N toques, sin límite), alertas manuales, contratos/valoraciones/pagos separados, stands, importación con perfiles + staging + conciliación, conexiones de integración, coordinación humano/Vambe/n8n y bitácora de auditoría. Temperatura y alertas automáticas se **derivan**.

## 5. Riesgos principales

Datos reales importados antes de aislar permisos · suposiciones sobre el remoto · cambiar `NOT NULL`/UNIQUE en tablas con trigger de inmutabilidad · romper Pabbly con triggers o constraints · mezclar proyectado con ventas en el dashboard · respuestas simultáneas de Vambe y n8n · exposición de adjuntos.

## 6. Decisiones que requieren aprobación (detalle en 10)

**P0:** ejecutar el script 11 y compartir resultados (V-1…V-3) · estructura de tenencia (D-01) · rol por defecto sin acceso (D-02) · aplicar 003/sucesor (D-03) · relajar `empleado_id` en `interactions` (D-04) · `opportunities` como fuente de verdad (D-05) · modelo de responsables (D-06) · prioridad de responsables en importación (D-07).
**P1:** mapeo de etapas y temperatura, significados de "Confirmado en base"/"Por agendar", roles Practicante y Operador, coordinación Vambe/n8n, archivado vs borrado del DEMO.

## 7. Cumplimiento de criterios de aceptación

| Criterio | Estado |
|---|---|
| 83 columnas documentadas | Sí (03, verificado por script: 83 filas, A…CE) |
| Comparación actual vs propuesta | Sí (04 §6) |
| Permisos por rol y proyecto | Sí (05) |
| Diagramas | Sí (04, Mermaid; relaciones marcadas como evidencia o propuesta) |
| Interfaz V1.0 intacta | Sí; no se modificó código (07) |
| Campos no soportados identificados | Sí (03 `estado_campo`, 04 §1.2) |
| Plan no destructivo | Sí (09) |
| Sin modificaciones a base de datos | Sí |
| Sin datos empresariales sensibles en entregables | Sí: solo conteos, catálogos y patrones; sin nombres, correos ni teléfonos |

**Detenido al terminar la documentación. No se inició ninguna implementación.**
