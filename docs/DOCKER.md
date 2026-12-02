# Docker - CRM ESCAPPARATE

Entorno de desarrollo (Vite) en Docker. Independiente de la demo estatica
`escaparate-rapport-docker/docker-compose.yml` (nginx, contenedor `escaparate-rapport-demo`).
Ambas usan el puerto 8080: no ejecutarlas a la vez.

## Requisitos
- Docker Desktop (WSL2). Node 22 (imagen `node:22-alpine`; Vite 8 requiere >=20.19 / >=22.12).
- `.env` con `VITE_SUPABASE_URL` y `VITE_SUPABASE_PUBLISHABLE_KEY` (ver `.env.example`).
  Solo claves publicas; nunca claves `service_role` con prefijo `VITE_`.

## Operacion diaria
    docker compose up -d --build   # primera vez o tras cambiar dependencias
    docker compose up -d           # arranque normal
    docker compose logs -f --tail=50
    docker compose ps
    docker compose exec escapparate-crm npm run build
    docker compose down            # detiene (conserva volumen node_modules)
    docker compose down -v         # ademas borra node_modules del volumen

URL: http://localhost:8080 (publicado solo en 127.0.0.1).
Modulos CRM: http://localhost:8080/escaparate-rapport-docker/rapport/index.html (y demas .html).

## Notas
- El codigo se monta como bind mount; `node_modules` vive en el volumen `crm_node_modules`.
- Hot reload mediante polling (`CHOKIDAR_USEPOLLING`).
- Tras cambiar `package.json`: `docker compose up -d --build` y `docker compose down -v` si hay conflictos de dependencias.
- `.dockerignore` excluye `.env`, `node_modules`, `dist` y `.git` del contexto de build.
