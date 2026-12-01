-- ============================================================================
-- ESCAPPARATE CRM · 003-security-leads-rls.sql   (SEGURIDAD — REVISAR ANTES)
-- Ejecutar SOLO después de 002 y de crear al menos un admin en user_roles.
--
-- RIESGO ACTUAL (confirmado en el JSON de inspección):
--   · "Empleados pueden consultar todos los leads"  → SELECT using (auth.uid() IS NOT NULL)
--   · "Empleados pueden editar todos los leads"     → UPDATE using/check (auth.uid() IS NOT NULL)
--   Cualquier usuario autenticado lee y modifica TODOS los leads (incluido
--   reasignar empleado_id). Las políticas PERMISSIVE se combinan con OR: agregar
--   una política restrictiva NO anula estas; hay que reemplazarlas.
--
-- IMPACTO EN PABBLY (no verificable desde el repo; confirmar antes):
--   · Si Pabbly escribe con service_role → NO se ve afectado (omite RLS).
--   · Si escribe con la clave anon/publicable sin sesión → ya hoy no puede insertar
--     (la política INSERT exige authenticated). No cambia nada.
--   · Si escribe con el JWT de un empleado: INSERT sigue igual (política intacta, exige
--     empleado_id = auth.uid()); UPDATE solo sobre leads propios.
--   · El trigger de clasificación (002) registra en la bitácora los UPDATE directos de
--     classification, también los de Pabbly.
-- Esta política conserva la política de INSERT existente sin tocarla.
-- ============================================================================
begin;

do $$
begin
  if not exists (select 1 from public.user_roles where role = 'admin' and is_active) then
    raise exception 'Crea primero un admin activo en public.user_roles (ver README-EJECUCION.md). Abortando para no dejar a nadie con acceso total.';
  end if;
end $$;

-- 1) Reemplazo de las políticas amplias por políticas con alcance.
drop policy if exists "Empleados pueden consultar todos los leads" on public.leads;
drop policy if exists "Empleados pueden editar todos los leads" on public.leads;

create policy "crm_leads_select_scoped" on public.leads
  for select to authenticated
  using (public.crm_is_staff() and (empleado_id = auth.uid() or public.crm_is_manager()));

-- Un vendedor solo edita sus leads y no puede reasignarlos por UPDATE directo
-- (la reasignación va por crm_assign_lead). Gestores pueden editar todos.
create policy "crm_leads_update_scoped" on public.leads
  for update to authenticated
  using (public.crm_is_staff() and (empleado_id = auth.uid() or public.crm_is_manager()))
  with check (public.crm_is_staff() and (empleado_id = auth.uid() or public.crm_is_manager()));

-- 2) Privilegios heredados excesivos: TRUNCATE/REFERENCES/TRIGGER para roles de aplicación.
revoke truncate, references, trigger on public.leads from anon, authenticated, service_role;
revoke truncate, references, trigger on public.empleados from anon, authenticated, service_role;

commit;

-- ============================================================================
-- REVERSIÓN (ejecutar solo si hay que volver al estado anterior):
--   begin;
--   drop policy if exists "crm_leads_select_scoped" on public.leads;
--   drop policy if exists "crm_leads_update_scoped" on public.leads;
--   create policy "Empleados pueden consultar todos los leads" on public.leads
--     for select to authenticated using (auth.uid() is not null);
--   create policy "Empleados pueden editar todos los leads" on public.leads
--     for update to authenticated using (auth.uid() is not null) with check (auth.uid() is not null);
--   -- (los privilegios TRUNCATE/REFERENCES/TRIGGER revocados no necesitan restaurarse)
--   commit;
-- ============================================================================
