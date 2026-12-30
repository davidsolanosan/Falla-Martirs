# AGENTS.md — Portal Falla Màrtirs

Documentación persistente del proyecto. **Leer antes de hacer cambios** — contiene
los errores ya cometidos y corregidos que NO hay que repetir.

## Qué es

Aplicación web interna de la comisión fallera **Falla Màrtirs** (gestión completa).
Los falleros consultan noticias, eventos, cuotas, lotería, compras y reservas del
Casal; la junta administra censo, familias, pagos, barra y contenidos.

- **Stack**: Vite + React 19 + TypeScript, Tailwind CSS 4, React Router 7
- **Backend**: Supabase (PostgreSQL) — acceso directo desde el cliente con anon key
- **i18n**: Bilingüe ES / Valencià. `src/lib/i18n.tsx`, hook `useTranslation()` → `t('key')`.
  Idioma por defecto **valencià**; persistido en `localStorage['falla_language']`.
- **Deploy**: Vercel (`vercel.json` con rewrite `(.*) → /`, NO `/index.html`)
- **PWA**: `public/service-worker.js` v2 + `manifest.json`

## Comandos

```bash
npm run dev     # http://localhost:3000
npm run build   # vite build
npm run lint    # tsc --noEmit  (typecheck, no hay ESLint)
```

No hay tests. La verificación es `npm run lint` + build + prueba manual.

## Arquitectura

```
src/
  App.tsx                       Rutas (ProtectedRoute + SectionGate)
  lib/supabase.ts               Cliente + TODAS las interfaces de tablas (fuente de verdad del esquema)
  lib/SupabaseContext.tsx       Capa de datos: estado global + CRUD + refresh (~2200 líneas)
  lib/i18n.tsx                  translations { es: {...}, va: {...} } + LanguageProvider
  lib/permissions.ts            Roles y permisos (lado cliente, solo cosmético)
  lib/auth.ts                   bcryptjs + validación de password (helpers)
  context/AuthContext.tsx       Autenticación propia, sesión, impersonación
  components/
    LayoutSimple.tsx            Sidebar + nav; menú admin anidado en "Administración"
    SectionGate.tsx             Envuelve secciones: muestra "en construcción" si disabled
    auth/                       LoginScreen, RegisterScreen
    barra/                      BarraUsuario (genera QR), BarraAdmin (escanea QR)
    ui/AppFeedback.tsx          appToast / appConfirm (usar SIEMPRE, nunca alert())
  pages/                        Vistas de usuario
  pages/administracion/         Panel de gestión
sql/                            Migraciones aplicadas en Supabase (ejecutar a mano en SQL Editor)
scripts/                        Utilidades puntuales (generar año lotería, datos de prueba)
supabase/functions/             Edge Functions (send-reset-email usa Resend)
database/                       HISTÓRICO — migraciones antiguas, no aplicar a ciegas
```

## Autenticación (custom, NO Supabase Auth)

Auth propia sobre `public.users`. `auth.uid()` siempre es NULL → **las políticas
RLS basadas en `auth.uid()` no funcionan**; toda tabla tiene la política abierta
`app_allow_all` (USING true). La seguridad real vive en:

- **Credenciales**: `public.user_credentials` (user_id PK → users.id, password_hash).
  Sin políticas RLS → la anon key NO puede leerla ni escribirla. `users.password_hash`
  YA NO EXISTE (columna eliminada).
- **RPCs SECURITY DEFINER** (grants a anon/authenticated):
  - `app_verify_password(user_id, password)` → bool. Comprueba `user_credentials`;
    si no hay fila, compara con la **contraseña inicial = DNI + año** de `birth_year`
    (extrae el año con regex `.*[/\-]` — birth_year puede ser "1980" o "15/03/1980").
  - `app_change_password(user_id, old_password, new_hash)` → verifica la vieja en
    servidor, guarda `p_new_hash` (bcrypt generado en cliente), pone
    `first_login=false`, `has_temp_password=false`, `password_changed_at=now()`.
  - `app_admin_reset_password(admin_id, admin_password, target_id)` → borra la
    credencial del target → vuelve a DNI+año. El admin demuestra su propia
    contraseña (guardada en `sessionStorage['falla_session_pw']` al login).
  - `app_reset_password_with_token(token, new_hash)` → flujo `/reset-password/:token`.
  - `app_set_initial_password(user_id, new_hash)` → solo si el user no tiene credencial.
  - `app_mark_first_login()` → marca `first_login=true` a quien no tiene credencial.
- **Edge Function** `send-reset-email`: genera token + guarda
  `password_reset_token`/`password_reset_expires` (24h) con service role y envía
  email vía Resend. Esas dos columnas tienen UPDATE revocado a la anon key.
- **Trigger** `log_auth_attempt()` en `users`: registra login/password_change en
  `auth_logs` detectando cambios en `last_login`/`password_changed_at`
  (NO tocar: ya rompió una vez por referenciar `password_hash` eliminado).

### Sesión

`localStorage['falla_session_user']` = user id → se revalida contra `users` al
cargar. `falla_session_impersonated` restaura impersonación. Logout limpia todo.

### Impersonación

Admins pueden "ver como" un fallero (`startImpersonation` desde Censo).
`useAuth().user` = efectivo, `realUser` = el admin real, `isImpersonating`.
Reglas: solo admin/master_admin; no impersonar a otros admins ni a uno mismo;
en impersonación solo se puede cambiar la contraseña del admin real.
Barra usa `realUser.id` para `validated_by`.

### Roles

`user` < `admin` < `master_admin` (columna `users.role`).
`lib/permissions.ts` — `master_admin` = todo + `roles`; `admin` = todo menos
`roles`; `user` = dashboard/documentos/configuracion. El acceso a secciones lo
controla además `section_status` (SectionGate: fail-open si no hay fila; admins
ven la sección con banner amarillo).

**Bypass superusuario** en `AuthContext.login`: `newalfree@gmail.com` +
`SUPER123A1980` salta la verificación. Mantener.

## Modelo de datos clave

### users
Censo completo de la comisión (importado de Excel `Cens complet.xlsx`).
Campos: name, surname, dni, birth_year (texto, puede ser "1980" o "dd/mm/aaaa"),
email, phone, address, poblacion, codigo_postal, sexo, cargo, recompensa,
codigo_jcf, numero_censo, tutor, telefon_tutor, category_id, role, + flags auth
(first_login, has_temp_password, last_login, login_attempts, locked_until,
password_reset_token/expires, password_changed_at).

**Tres familias por usuario** (¡no confundir!):
- `family_id` — familia de **cuotas** (dónde paga la cuota mensual/anual)
- `event_family_id` — familia de **eventos** (desde dónde se apunta a actos)
- `extras_family_id` — familia que **paga los extras** (eventos, barra).
  Fallback siempre: `extras_family_id || event_family_id || family_id`

### families
`ticket_start`/`ticket_end` (rango numeración papeletas; `ordinary_tickets` se
calcula por trigger si se definen), `ordinary_tickets`, `christmas_tickets`,
`child_tickets`, `horta_tickets`. Representantes en tabla aparte
`family_representatives` (family_id, user_id) — gestionada por `setRepresentatives`.

### categories
Cuota por categoría: `quotaamount` (todo minúsculas, no `quota_amount`),
min_age, max_age. En Censo la categoría mostrada se deriva por edad
(`displayCategory`, con color), no solo por `category_id`.

### quotas
Pago por familia/mes: base_amount, lottery_discount, total_amount, paid_amount,
status pending/partial/paid. En `Cuotas` el cálculo es: coste anual = Σ cuotas de
categoría de miembros; beneficio lotería resta; cuota mensual = (anual − beneficio)
÷ 12. A eso se **suman extras**: coste de eventos (`event_registrations`) y barra
(`qr_tickets` validados) imputados por familia de extras.

### lotería
- `lottery_dates`: los ~50 sorteos del año fallero (abril→marzo, sábados; en
  diciembre solo los 2 primeros — ver `scripts/generate-current-year.cjs`).
  Campos: date, name, special, lottery_type (ordinary/christmas/child/horta),
  lottery_price (0.50 ordinario / 2.50 especial), primitive_price (0.30, NULL en
  especiales), donation_price (0.20/0.50), prize_amount, *_benefit.
- `lottery_tickets`: papeleta por sorteo/usuario/familia (lottery_number,
  primitive_numbers[], importes, is_paid).
- `lottery_prizes`: premios por sorteo (prize_type lottery/primitive,
  prize_category, winning_number o winning_numbers[]).
- `monthly_lottery_prices`: precio/descuento de papeleta por mes (discount ~0.50€
  que se descuenta de la cuota).

### events
`events` (title, event_date, registration_deadline, includes_meal, site, time,
news_id → noticia auto-generada). Precios por categoría en `event_prices`
(category_id, price, includes_meal). Inscripciones en `event_registrations`
(user_id, family_id, event_family_id, category_id, includes_meal, total_price,
meal_option_id). Menús opcionales en `event_meal_options` (name, extra_cost) —
si el evento no tiene opciones, checkbox sí/no de comida.

### petitions = "Compras" (¡nombre visible!)
Tablas siguen llamándose `petition_*`, la ruta sigue `/peticiones`, pero **toda
etiqueta visible dice "Compras"/"Compres"** (navPetitions, navAdminPetitions).
- `petition_categories` (Ropa, Insignias, Bandas, Accesorios; icono Lucide+color)
- `petition_articles` (name, section, category_id, gender, sizes[], price, available)
- `petitions` (user_id, family_id, items JSONB, total_amount, status
  pending/delivered/cancelled, cancellation_reason)
- `petition_payments` (petition_id, amount, payment_month → mes en que se cobra
  el extra dentro de la cuota)

### barra (QR)
`qr_products` (name, price, is_active o ventana active_from/until).
`qr_tickets`: usuario genera QR (product+cantidad, precio congelado, status
pending) → admin escanea con html5-qrcode en `BarraAdminPage` → validate
(validated_by/at) o cancel. Los validados se suman a las cuotas vía familia de
extras. Realtime habilitado (REPLICA IDENTITY FULL + supabase_realtime).
`BarraUsuario` se renderiza como tab "bar" dentro de `pages/Peticiones.tsx`.

### casal
`casal_settings` (1 fila: daily_price, rules, blocked_dates[]).
`casal_rentals` (user_id, rental_date, status pending/approved/rejected/cancelled,
price, notes).

### otros
`news` (status draft/published/hidden), `news_reads`, `section_status`
(seccion PK → enabled), `auth_logs`, vistas `users_with_login_permission` /
`auth_stats` (viven sobre user_credentials).

## Errores YA cometidos — no repetir

1. **pgcrypto vive en `extensions`**, no en `public`. Calificar
   `extensions.crypt(...)` en funciones SQL o error 42883. Además bcryptjs genera
   `$2b$` y pgcrypto quiere `$2a$` → `replace(p_hash, '$2b$', '$2a$')`.
   (fix-crypt-schema.sql)
2. **Verificación de contraseña es server-side** (RPC app_*). NUNCA hacer
   `bcrypt.compare` en el cliente para login — los hashes no son accesibles.
   `hashPassword` en cliente solo para GENERAR el hash a guardar.
3. **Políticas RLS recursivas**: cualquier política con subquery a `users` sobre
   la propia `users` = recursión infinita (42P17). El hardening eliminó TODAS las
   políticas legadas y creó `app_allow_all`. No crear políticas por-rol basadas
   en `auth.uid()` — no funciona con auth custom.
4. **FKs a auth.users**: auth.users está vacía; todas las FKs deben apuntar a
   `public.users` (fix-auth-users-fks.sql). Insertar IDs reales contra FK a
   auth.users = error 23503.
5. **`users.password_hash` no existe**: no escribirla, no leerla, no referenciarla
   en triggers/vistas. El trigger `log_auth_attempt` usa `password_changed_at`.
6. **Categorías permitidas para login**: solo Juvenil, Adulto, Jubilado (según
   docs; `hasLoginPermission` en lib/auth.ts está desfasado con 'Adult'/'Jubilat'
   — la verificación real es la RPC + primer-login).
7. **Familias**: inscripciones a eventos → `event_family_id`; extras (eventos,
   barra, compras) → `extras_family_id` con fallback `event_family_id` →
   `family_id`. Cuotas → `family_id`.
8. **Vercel**: rewrite a `/` (no `/index.html`) o subrutas dan 404.
9. **Service worker**: v2 actual con update-check en cada carga y limpieza de
   caches antiguos; hubo bundles viejos recurrentes (commit PWA). No cachear
   llamadas a Supabase.
10. **SQL se ejecuta a mano** en Supabase Dashboard → SQL Editor ("without RLS"
    para funciones). Los scripts de `sql/` son migraciones ya aplicadas o
    pendientes — leer su cabecera antes de ejecutar.
11. **UI feedback**: usar `appToast`/`appConfirm` de `components/ui/AppFeedback`
    (host montado en App). Hay `alert()` legados que se van migrando.
12. **Emails con mayúsculas = login roto**: `.eq('email', ...)` en PostgREST es
    case-sensitive y el login hace `toLowerCase()` → "Usuario no encontrado".
    Emails SIEMPRE normalizados (`trim().toLowerCase()`) al escribir
    (UserFormModal, RegisterScreen, ImportCensusModal) y al comparar.
    (normalize-user-emails.sql)
13. **Secrets hardcodeados**: `src/lib/supabase.ts` tiene URL+anon key en el
    código (la anon key es pública por diseño; no añadir service role keys en
    el frontend jamás). `.env.local` existe pero el cliente usa las constantes.

## Convenciones

- Labels/UI en valencià y castellano vía `t()`; las claves nuevas van en AMBOS
  diccionarios (`translations.es` y `translations.va`) — si falta en `va` cae
  al `es`, si falta en `es` devuelve la key.
- Commits: prefijos tipo `FIX:`, `I18N:`, `COMPRES:`, mensajes en valencià/castellano.
- Año fallero = abril→marzo. Al crear año nuevo: `scripts/generate-current-year.cjs`
  + `sql/insert-current-year.sql` (BONO: precios lottery/primitive/donation por sorteo).
- Iconos: lucide-react + heroicons (mezclados, ambas libs instaladas).
- Color corporativo: `#464971` (azul índigo oscuro).
