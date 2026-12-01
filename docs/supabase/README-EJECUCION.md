# Ejecución de la migración (Supabase SQL Editor)

Proyecto: **escapparate** (`desetcjpcqpgmdenqmxh`). Nada de esto está aplicado aún.

## Antes de empezar
1. **Respaldo**: Dashboard → Database → Backups (confirma un backup reciente o PITR). Opcional: `pg_dump` del esquema `public`.
2. **Pabbly**: anota con qué credencial escribe (service_role, o JWT de un empleado) y haz una prueba de alta de lead **antes** y **después** de cada paso.
3. Todo el SQL de 002 y 003 corre en una transacción: si falla, no queda nada a medias.

## Orden
| # | Archivo | Qué hace | Riesgo |
|---|---|---|---|
| 1 | `002-crm-migration.sql` | Crea tablas, columnas (`leads.phone`, `leads.last_interaction_at`), funciones, triggers, RLS y privilegios de las tablas **nuevas**. No toca políticas de leads/empleados. | Bajo (aditivo). Agrega 1 trigger AFTER UPDATE OF classification en `leads`. |
| 2 | Crear admin (abajo) | Da rol explícito de administrador. | — |
| 3 | `004-…` Parte A | Verifica creación, RLS, privilegios, funciones. | Solo lectura |
| 4 | `004-…` Parte B | Prueba con rollback forzado (requiere 2 empleados de prueba). | Sin persistencia |
| 5 | Prueba Pabbly | Alta y actualización de un lead de prueba. | — |
| 6 | `003-security-leads-rls.sql` | **Quita el acceso total de todos los autenticados a leads.** Revisar el encabezado. | Medio: cambia lo que ve cada usuario. |
| 7 | `004-…` Parte A y B otra vez | Confirma aislamiento entre vendedores. | — |

## Crear el primer admin (paso 2)
```sql
-- Sustituye por TU user id (Authentication → Users). Debe existir en public.empleados.
insert into public.user_roles (user_id, role) values ('<TU-UUID>', 'admin')
on conflict (user_id) do update set role = 'admin', is_active = true;
```
Supervisores: `role = 'supervisor'`. Un empleado sin fila en `user_roles` es **vendedor**. Para excluir a alguien del directorio de vendedores, dale rol `admin`/`supervisor` o `is_active = false`.

## Datos de configuración que debes cargar tú (no se inventaron)
```sql
insert into public.campaigns (name) values ('<nombre real>');
insert into public.products (name, kind) values ('<nombre real>', 'servicio');   -- 'producto' | 'servicio'
insert into public.channel_accounts (channel_id, display_name, external_account_id, phone_number)
select id, 'WhatsApp ESCAPPARATE', '<phone_number_id>', '<número>' from public.channels where code = 'whatsapp';
-- Para el agente (identidad verificada del vendedor):
insert into public.seller_identities (empleado_id, provider, external_id) values ('<empleado uuid>', 'whatsapp', '<número en dígitos, sin +>');
```
Storage: crea el bucket **privado** `chat-attachments` (Storage → New bucket, *Public* desactivado) y añade una política de SELECT para `authenticated` en `storage.objects` acorde a tu convención de rutas. No se hace pública ninguna URL.

## Reversión (no destructiva por defecto)
- **003**: bloque de reversión al final del archivo.
- **002**: no borra nada existente. Para desactivar el uso sin perder datos basta con no desplegar el frontend nuevo. Si hace falta retirar objetos **nuevos** (y solo si están vacíos o ya respaldados), necesitará una autorización separada porque implica `DROP`; el orden inverso es: triggers → funciones `crm_*` → tablas nuevas → columnas `leads.phone` / `leads.last_interaction_at`. Los datos de `leads`/`empleados` no se alteran en ningún caso.
