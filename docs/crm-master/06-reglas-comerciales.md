# 06 · Reglas comerciales

Etiquetas: **[EXCEL]** observado en el archivo · **[REPO]** observado en código · **[P]** propuesta · **[?]** a confirmar.

## 1. Estados

### 1.1 Journey observado en el Excel (L) [EXCEL]
Lista válida (15): Prospecto nuevo · En prospección · Contactado · Con respuesta · Interesado / calificado · Reunión closer · Propuesta enviada · Negociación · Aceptado · Contrato enviado · Contrato firmado · Pago parcial / pendiente · Pagado · Desestimado por varios · Desestimado sin respuesta.

Observados con datos (12): ver 02 §3.2. Sin datos: Negociación, Aceptado, Desestimado sin respuesta.

### 1.2 Etapas que usa hoy el frontend [REPO]
`new, contacted, interested, followup, proposal_sent, negotiation, won, lost` (`STAGES` en `crm-api.js`). **No son equivalentes** a las del Excel (p. ej. no existe "Reunión closer", "Contrato firmado", "Pago parcial").

### 1.3 Propuesta de mapeo [P/?]
| Excel | Etapa técnica propuesta | Tipo |
|---|---|---|
| Prospecto nuevo | `new_prospect` | abierta |
| En prospección | `prospecting` | abierta |
| Contactado | `contacted` | abierta |
| Con respuesta | `replied` | abierta |
| Interesado / calificado | `qualified` | abierta |
| Reunión closer | `closer_meeting` | abierta |
| Propuesta enviada | `proposal_sent` | abierta |
| Negociación | `negotiation` | abierta |
| Aceptado | `accepted` | abierta |
| Contrato enviado | `contract_sent` | abierta |
| Contrato firmado | `contract_signed` | abierta (con contrato) |
| Pago parcial / pendiente | `payment_partial` | abierta (con contrato) |
| Pagado | `paid` | final (ganada) |
| Desestimado por varios | `discarded_multiple` | final (perdida) |
| Desestimado sin respuesta | `discarded_no_response` | final (perdida) |

Las etapas viven en `journey_stages` del journey de cada proyecto; el mapeo a `won/lost` del frontend actual se conserva como atributo `outcome` (`open|won|lost`).

## 2. Journey del Foro ESG como configuración independiente
- Cada proyecto/producto puede tener su journey (`journeys` → `journey_stages` con `sort_order`, `outcome`, `default_temperature`, `requires_contract`, `requires_reason`).
- El Foro ESG es **un registro de configuración**, no código. Otros productos (recargas, otros eventos) pueden definir journeys más cortos sin cambiar el esquema.
- El historial de etapas guarda `journey_id` y `stage_id` vigentes en ese momento, por lo que cambiar un journey no reescribe el pasado.
- Reglas de transición (p. ej. no pasar a "Contrato firmado" sin contrato; no pasar a "Pagado" sin pago) se parametrizan en `journey_stages`. En el frontend actual existen `sale_required_to_mark_won` y `confirmed_sale_prevents_stage_change` [REPO]: se conservan como regla del journey.

## 3. Temperatura comercial [EXCEL/P]
Valores: **Congelador, Frío, Tibio, Comal**.

| Etapa | Temperatura por defecto (regla del Excel) |
|---|---|
| Prospecto nuevo, En prospección | Congelador |
| Contactado | Frío |
| Con respuesta | Tibio |
| Resto de etapas abiertas | Comal |
| Desestimado | (sin temperatura) |

- La fórmula original está rota (02, F-1); la **regla documentada** es la de la tabla.
- Propuesta: temperatura **derivada** + `temperature_override` con motivo. 4 valores manuales existentes contradicen la regla [?: ¿se respetan como override?].
- `lead_classifications` (Buzón de voz, Propuesta enviada, Ocupado, Fuera de servicio) **no es temperatura**; se conserva como resultado de llamada.

## 4. Próxima acción y alertas
| Elemento | Regla [EXCEL] | Propuesta |
|---|---|---|
| Próxima acción | texto libre | `next_action_text` normalizado a catálogo (“N.º toque”, reunión, enviar propuesta…) + texto libre opcional |
| Fecha | puede faltar o ser texto | `next_action_at`; si no es fecha válida no se inventa |
| Alerta automática | `SIN FECHA`, `VENCIDA` (< hoy), `HOY`, `EN TIEMPO`; se omite en etapas desestimadas y con alerta manual pendiente | **Derivada en consulta** (zona horaria de la organización) |
| Alerta manual | motivo, fecha límite, estado (Pendiente/Resuelta) | `opportunity_alerts`, con prioridad sobre la automática |
| Alerta vigente | manual si Pendiente (`MANUAL SIN FECHA/VENCIDA/HOY/PENDIENTE`) si no la automática | Vista |

84 % de las oportunidades están `SIN FECHA`: es un indicador de planificación, no de incumplimiento. [?] ¿Se muestran todas como alerta o solo las que superan un umbral?

## 5. Motivos de pérdida
Columna AL vacía; dashboard sin datos. [REPO] `lead_products.lost_reason` existe como texto libre y `crm_update_product_stage` exige `p_reason`. [P] Catálogo configurable por proyecto (`lost_reasons`), texto libre adicional, obligatorio al pasar a una etapa `outcome='lost'`. `Descarte / rebote` (AK) se conserva separado como `decision_status` (`undecided` por defecto).

## 6. Contratos
Estados Excel: Sin enviar · Borrador · Enviado · Firmado · Cancelado · **Confirmado en base** (6 casos) [?: significado a confirmar].
Propuesta: `contracts.status ∈ {not_sent, draft, sent, signed, cancelled, confirmed_in_base}`; un contrato por oportunidad por defecto, con soporte de adendas (múltiples contratos). Un contrato firmado **no** crea venta ni pago por sí solo.

## 7. Dinero: cuatro conceptos separados
| Concepto | Fuente | Regla |
|---|---|---|
| **Proyectado** | `opportunity_valuations` | Estimación del vendedor/administrador |
| **Referencia de catálogo** | `AB = Referencia de catálogo` | Precio de lista; nunca ingreso |
| **Pactado** | `contract_amounts` | Importe acordado (impuestos/moneda explícitos; USD sin impuestos en el Excel) |
| **Venta confirmada** | `sales.status = confirmed` | Solo con acción explícita; cancelable con motivo |
| **Pago recibido** | `payments` | Solo con fecha e importe reales |

Estados de pago del Excel (`Sin Pago, Pendiente, Por confirmar, Anticipo recibido, Pago Parcial, Pagado`) son **informativos**: sirven para el estado agregado, pero **no** generan pagos. "Anticipo" (fuera de catálogo) se mapea a `Anticipo recibido` solo si se aprueba [?].
Dashboard: nunca sumar monedas distintas (ya implementado `sumByCurrency`).

## 8. Stands y módulos comprometidos
`stand_commitments(opportunity_id, size_code, modules_count, stand_numbers[], status)`. Reglas [P]: número de stand único por evento/proyecto; módulos ≥ 0; "Sin stand" = sin compromiso. 2 filas actuales tienen stand sin módulos [?: ¿válido?].

## 9. Contacto: intento, respuesta, IA, humano
| Concepto | Definición propuesta | Dato |
|---|---|---|
| Contacto intentado | Existe un toque con medio | `media_code ≠ null` |
| Respuesta recibida | El prospecto contestó con interés o sin calificar | `response_outcome ∈ {interest, unqualified}` |
| Sin respuesta | Se registró que no respondió | `response_outcome = no_response` |
| Por confirmar | Medio o resultado no verificado | `unconfirmed` |
| Atención por IA | Agente automatizado atendió | `handled_by_kind = ai` |
| Contacto humano efectivo | Humano interactuó **y** hubo respuesta | `handled_by_kind = human` ∧ respuesta recibida |

### Toque completo (definición original respetada)
**Medio y respuesta registrados.** Consecuencia: “Sin respuesta registrada” **sí** completa un toque (el resultado quedó registrado) pero **no** cuenta como respuesta recibida. Los reportes deben mostrar ambas métricas separadas.

### SDR sin registro
**No se deduce que un prospecto sin SDR nunca fue contactado**: 11 oportunidades sin SDR tienen toques. El estado “contactado” se calcula solo desde toques/interacciones, nunca desde la ausencia de responsable.

## 10. SDR, closer y responsable operativo
- **SDR**: prospecta y califica hasta pasar a closer.
- **Closer**: lleva reunión y cierre.
- **Responsable operativo**: entrega posterior a la venta (stands, contrato) [?: confirmar si existe en la operación real].
- Una persona puede tener varios roles (vendedor multiskill) en oportunidades distintas.
- Traspaso SDR→closer: evento registrado en historial de asignaciones y de etapas (“Reunión closer”).
- Regla de prioridad en importaciones [?]: no sobrescribir un responsable existente salvo regla aprobada; propuesta por defecto: **gana el responsable ya registrado en el CRM**, el del archivo se anota como conflicto.

## 11. Reglas específicas del Foro ESG
- Responsable de origen inicial de Vambe – Foro ESG: **Hannia** (regla comercial indicada). No se crea su usuario ni se modifican asignaciones externas en esta fase; se registra como `assignee_label` hasta que exista un empleado verificado.
- Lotes de origen (Excel I): conservados como procedencia; la definición de los 4 lotes es contradictoria [?].

## 12. Pendientes de confirmación
1. Significado de "Confirmado en base" (contrato).
2. Mapeo definitivo Excel ↔ etapas técnicas y `won/lost`.
3. Temperatura manual: ¿override válido?
4. Catálogo de motivos de pérdida y de próxima acción.
5. Existencia y definición de "responsable operativo".
6. Regla de prioridad de responsables en importación.
7. Zona horaria de fechas sin hora.
