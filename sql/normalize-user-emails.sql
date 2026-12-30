-- ============================================================
-- FIX: emails con mayúsculas impiden el login
-- ============================================================
-- El login normaliza el email introducido a minúsculas
-- (email.toLowerCase()) pero la búsqueda usa .eq(), que en
-- PostgREST ES case-sensitive. Los usuarios cuyo email se
-- guardó con mayúsculas (importaciones del censo, emails
-- auto-generados DNI@falla-martirs.com con la letra en
-- mayúscula, correos reales tipo "Loteperlida@...") reciben
-- "Usuario no encontrado" y no pueden entrar NUNCA.
--
-- 75 usuarios afectados a 2026-12-30.
-- Verificado previamente: no hay colisiones al pasar a
-- minúsculas (ningún par de emails difiere solo en case).
--
-- EJECUTAR EN: Supabase Dashboard -> SQL Editor
-- ============================================================

-- Diagnóstico previo (opcional): emails que se van a tocar
-- SELECT id, email FROM public.users
-- WHERE email IS NOT NULL AND email <> lower(btrim(email));

UPDATE public.users
SET email = lower(btrim(email))
WHERE email IS NOT NULL
  AND email <> lower(btrim(email));

-- Verificación: no debe quedar ninguno con mayúsculas o espacios
SELECT COUNT(*) AS emails_no_normalizados
FROM public.users
WHERE email IS NOT NULL
  AND email <> lower(btrim(email));
