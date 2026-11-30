-- Signed-in users must not write tables directly with the browser key.
-- The web app reads and writes everything through the API (service role),
-- which bypasses these grants. Without this, a user could raise their own
-- credits or admin flag, or insert phone numbers, straight from the browser.

DROP POLICY IF EXISTS "Users can update own account" ON public.accounts;

REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON ALL TABLES IN SCHEMA public FROM anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON TABLES FROM anon, authenticated;

-- Credit functions are for the server only.
REVOKE EXECUTE ON FUNCTION public.deduct_credits FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.add_credits FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.deduct_credits TO service_role;
GRANT EXECUTE ON FUNCTION public.add_credits TO service_role;
