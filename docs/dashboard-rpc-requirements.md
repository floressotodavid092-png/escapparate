# Requerimientos de agregación para el dashboard (no ejecutados)

El dashboard calcula KPI en el navegador con lecturas paginadas (máx. 5 000 filas de `sales` y de `lead_products`), respetando RLS.
Para volúmenes mayores se necesitan RPC/vistas `SECURITY INVOKER` (respetan RLS), solo lectura:

- `crm_dashboard_sales_summary(p_from, p_to, p_group)` — ventas confirmadas/canceladas, conteo e importe agrupado por moneda y por vendedor, línea, producto o campaña.
- `crm_dashboard_funnel()` — conteo de `lead_products` por `stage`.
- `crm_dashboard_followups()` — pendientes y vencidos (`next_followup_at`).
- Cobros efectivos: no existe tabla de pagos; requiere diseño de `payments` antes de mostrar cobros.
- Ventas del vendedor tras reasignación: la política de `sales` depende del acceso al lead; un histórico completo por vendedor requeriría una vista con `sales.seller` explícito.
