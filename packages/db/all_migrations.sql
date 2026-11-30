-- ===== 001_create_accounts.sql =====
-- 001_create_accounts.sql
-- Core accounts table (tenants/customers of the platform)

CREATE TABLE IF NOT EXISTS public.accounts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    auth_user_id UUID UNIQUE NOT NULL,  -- Links to Supabase auth.users
    email TEXT UNIQUE NOT NULL,
    company_name TEXT DEFAULT '',
    phone TEXT DEFAULT '',
    plan TEXT DEFAULT 'trial' CHECK (plan IN ('trial','starter','growth','enterprise')),
    credits DECIMAL(12,2) DEFAULT 50.00,
    is_admin BOOLEAN DEFAULT false,
    developer_mode BOOLEAN DEFAULT false,
    onboarded BOOLEAN DEFAULT false,
    created_at TIMESTAMPTZ DEFAULT now(),
    updated_at TIMESTAMPTZ DEFAULT now()
);

-- Auto-update updated_at
CREATE OR REPLACE FUNCTION update_updated_at()
RETURNS TRIGGER AS $$
BEGIN NEW.updated_at = now(); RETURN NEW; END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER accounts_updated_at
    BEFORE UPDATE ON public.accounts
    FOR EACH ROW EXECUTE FUNCTION update_updated_at();

-- RLS
ALTER TABLE public.accounts ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Users can read own account"
    ON public.accounts FOR SELECT
    USING (auth.uid() = auth_user_id);

CREATE POLICY "Users can update own account"
    ON public.accounts FOR UPDATE
    USING (auth.uid() = auth_user_id);

-- ===== 002_create_employees.sql =====
-- 002_create_employees.sql
-- AI agents (called "employees") created by each account

CREATE TABLE IF NOT EXISTS public.employees (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id UUID NOT NULL REFERENCES public.accounts(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    language TEXT DEFAULT 'hi-IN',
    voice_provider TEXT DEFAULT 'cartesia' CHECK (voice_provider IN ('cartesia','sarvam')),
    voice_id TEXT DEFAULT '',
    voice_tier TEXT DEFAULT 'standard' CHECK (voice_tier IN ('standard','premium')),
    greeting TEXT DEFAULT 'Namaste! Main aapki kaise madad kar sakti hoon?',
    system_prompt TEXT DEFAULT '',
    knowledge_base TEXT DEFAULT '',
    capture_fields TEXT[] DEFAULT ARRAY['name','interest'],
    mode TEXT DEFAULT 'instant' CHECK (mode IN ('instant','bulk','inbound')),
    tools_enabled TEXT[] DEFAULT ARRAY['capture_field'],
    max_call_duration_s INTEGER DEFAULT 300,
    is_active BOOLEAN DEFAULT true,
    is_published BOOLEAN DEFAULT false,
    slug TEXT UNIQUE,
    webhook_url TEXT DEFAULT '',
    webhook_secret TEXT DEFAULT encode(gen_random_bytes(32), 'hex'),
    created_at TIMESTAMPTZ DEFAULT now(),
    updated_at TIMESTAMPTZ DEFAULT now()
);

CREATE INDEX idx_employees_account ON public.employees(account_id);
CREATE INDEX idx_employees_slug ON public.employees(slug);

CREATE TRIGGER employees_updated_at
    BEFORE UPDATE ON public.employees
    FOR EACH ROW EXECUTE FUNCTION update_updated_at();

ALTER TABLE public.employees ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Users can CRUD own employees"
    ON public.employees FOR ALL
    USING (account_id IN (SELECT id FROM public.accounts WHERE auth_user_id = auth.uid()));

-- ===== 003_create_calls.sql =====
-- 003_create_calls.sql
-- Every call made or received

CREATE TABLE IF NOT EXISTS public.calls (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id UUID NOT NULL REFERENCES public.accounts(id),
    employee_id UUID REFERENCES public.employees(id),
    phone_number TEXT NOT NULL,
    direction TEXT DEFAULT 'outbound' CHECK (direction IN ('outbound','inbound')),
    status TEXT DEFAULT 'pending' CHECK (status IN ('pending','ringing','connected','completed','failed','no_answer')),
    duration_seconds INTEGER DEFAULT 0,
    credits_used DECIMAL(10,2) DEFAULT 0,
    transcript JSONB DEFAULT '[]'::jsonb,
    summary TEXT DEFAULT '',
    sentiment TEXT DEFAULT '',
    captured_fields JSONB DEFAULT '{}'::jsonb,
    recording_url TEXT DEFAULT '',
    campaign_id UUID,
    lead_id UUID,
    started_at TIMESTAMPTZ,
    ended_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ DEFAULT now()
);

CREATE INDEX idx_calls_account ON public.calls(account_id);
CREATE INDEX idx_calls_employee ON public.calls(employee_id);
CREATE INDEX idx_calls_status ON public.calls(status);
CREATE INDEX idx_calls_created ON public.calls(created_at DESC);

ALTER TABLE public.calls ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Users can read own calls"
    ON public.calls FOR SELECT
    USING (account_id IN (SELECT id FROM public.accounts WHERE auth_user_id = auth.uid()));

-- ===== 004_create_campaigns.sql =====
-- 004_create_campaigns.sql

CREATE TABLE IF NOT EXISTS public.campaigns (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id UUID NOT NULL REFERENCES public.accounts(id),
    employee_id UUID NOT NULL REFERENCES public.employees(id),
    name TEXT NOT NULL,
    status TEXT DEFAULT 'draft' CHECK (status IN ('draft','active','paused','completed','cancelled')),
    total_contacts INTEGER DEFAULT 0,
    completed_calls INTEGER DEFAULT 0,
    successful_calls INTEGER DEFAULT 0,
    failed_calls INTEGER DEFAULT 0,
    calling_hours JSONB DEFAULT '{"start":"09:00","end":"18:00"}'::jsonb,
    retry_schedule JSONB DEFAULT '[30,120,1440]'::jsonb,
    max_retries INTEGER DEFAULT 3,
    skip_dnd BOOLEAN DEFAULT true,
    created_at TIMESTAMPTZ DEFAULT now(),
    updated_at TIMESTAMPTZ DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.campaign_contacts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campaign_id UUID NOT NULL REFERENCES public.campaigns(id) ON DELETE CASCADE,
    phone_number TEXT NOT NULL,
    name TEXT DEFAULT '',
    custom_fields JSONB DEFAULT '{}'::jsonb,
    status TEXT DEFAULT 'pending' CHECK (status IN ('pending','queued','calling','completed','failed','dnd_blocked','skipped')),
    call_id UUID REFERENCES public.calls(id),
    attempts INTEGER DEFAULT 0,
    next_retry_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ DEFAULT now()
);

CREATE INDEX idx_campaign_contacts_campaign ON public.campaign_contacts(campaign_id);
CREATE INDEX idx_campaign_contacts_status ON public.campaign_contacts(status);

CREATE TRIGGER campaigns_updated_at
    BEFORE UPDATE ON public.campaigns
    FOR EACH ROW EXECUTE FUNCTION update_updated_at();

ALTER TABLE public.campaigns ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campaign_contacts ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Users can CRUD own campaigns"
    ON public.campaigns FOR ALL
    USING (account_id IN (SELECT id FROM public.accounts WHERE auth_user_id = auth.uid()));

CREATE POLICY "Users can CRUD own campaign contacts"
    ON public.campaign_contacts FOR ALL
    USING (campaign_id IN (
        SELECT id FROM public.campaigns WHERE account_id IN (
            SELECT id FROM public.accounts WHERE auth_user_id = auth.uid()
        )
    ));

-- ===== 005_create_leads_billing_numbers.sql =====
-- 005_create_leads_billing_numbers.sql

-- Leads captured from calls
CREATE TABLE IF NOT EXISTS public.leads (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id UUID NOT NULL REFERENCES public.accounts(id),
    employee_id UUID REFERENCES public.employees(id),
    call_id UUID REFERENCES public.calls(id),
    phone_number TEXT,
    name TEXT DEFAULT '',
    captured_data JSONB DEFAULT '{}'::jsonb,
    outcome TEXT DEFAULT '' CHECK (outcome IN ('','interested','not_interested','callback','no_answer','wrong_number')),
    notes TEXT DEFAULT '',
    created_at TIMESTAMPTZ DEFAULT now()
);

CREATE INDEX idx_leads_account ON public.leads(account_id);
CREATE INDEX idx_leads_outcome ON public.leads(outcome);

-- Phone numbers (rented)
CREATE TABLE IF NOT EXISTS public.phone_numbers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id UUID NOT NULL REFERENCES public.accounts(id),
    number TEXT UNIQUE NOT NULL,
    provider TEXT DEFAULT 'exotel',
    channels INTEGER DEFAULT 1,
    monthly_cost DECIMAL(10,2) DEFAULT 649.00,
    is_active BOOLEAN DEFAULT true,
    assigned_employee_id UUID REFERENCES public.employees(id),
    created_at TIMESTAMPTZ DEFAULT now()
);

-- Credit transactions
CREATE TABLE IF NOT EXISTS public.credit_transactions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id UUID NOT NULL REFERENCES public.accounts(id),
    amount DECIMAL(12,2) NOT NULL,  -- positive=topup, negative=usage
    type TEXT NOT NULL CHECK (type IN ('topup','call_usage','number_rental','bonus','refund','ai_action')),
    reference_id UUID,
    description TEXT DEFAULT '',
    balance_after DECIMAL(12,2) NOT NULL,
    created_at TIMESTAMPTZ DEFAULT now()
);

CREATE INDEX idx_credit_tx_account ON public.credit_transactions(account_id);
CREATE INDEX idx_credit_tx_created ON public.credit_transactions(created_at DESC);

-- Developer API keys
CREATE TABLE IF NOT EXISTS public.api_keys (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id UUID NOT NULL REFERENCES public.accounts(id),
    key_hash TEXT UNIQUE NOT NULL,
    key_prefix TEXT NOT NULL,   -- First 8 chars for display
    name TEXT DEFAULT 'Default',
    is_active BOOLEAN DEFAULT true,
    last_used_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ DEFAULT now()
);

-- RLS for all tables
ALTER TABLE public.leads ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.phone_numbers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.credit_transactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.api_keys ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Users can read own leads" ON public.leads FOR ALL
    USING (account_id IN (SELECT id FROM public.accounts WHERE auth_user_id = auth.uid()));

CREATE POLICY "Users can read own numbers" ON public.phone_numbers FOR ALL
    USING (account_id IN (SELECT id FROM public.accounts WHERE auth_user_id = auth.uid()));

CREATE POLICY "Users can read own transactions" ON public.credit_transactions FOR SELECT
    USING (account_id IN (SELECT id FROM public.accounts WHERE auth_user_id = auth.uid()));

CREATE POLICY "Users can manage own api keys" ON public.api_keys FOR ALL
    USING (account_id IN (SELECT id FROM public.accounts WHERE auth_user_id = auth.uid()));

-- Stored procedure: atomic credit deduction
CREATE OR REPLACE FUNCTION deduct_credits(
    p_account_id UUID,
    p_amount DECIMAL,
    p_type TEXT,
    p_reference_id UUID DEFAULT NULL,
    p_description TEXT DEFAULT ''
) RETURNS JSONB AS $$
DECLARE
    v_balance DECIMAL;
    v_new_balance DECIMAL;
BEGIN
    SELECT credits INTO v_balance FROM public.accounts WHERE id = p_account_id FOR UPDATE;

    IF v_balance IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Account not found');
    END IF;

    IF v_balance < p_amount THEN
        RETURN jsonb_build_object('success', false, 'error', 'Insufficient credits', 'balance', v_balance);
    END IF;

    v_new_balance := v_balance - p_amount;

    UPDATE public.accounts SET credits = v_new_balance WHERE id = p_account_id;

    INSERT INTO public.credit_transactions (account_id, amount, type, reference_id, description, balance_after)
    VALUES (p_account_id, -p_amount, p_type, p_reference_id, p_description, v_new_balance);

    RETURN jsonb_build_object('success', true, 'balance', v_new_balance, 'deducted', p_amount);
END;
$$ LANGUAGE plpgsql;

-- Stored procedure: add credits
CREATE OR REPLACE FUNCTION add_credits(
    p_account_id UUID,
    p_amount DECIMAL,
    p_type TEXT,
    p_reference_id UUID DEFAULT NULL,
    p_description TEXT DEFAULT ''
) RETURNS JSONB AS $$
DECLARE
    v_new_balance DECIMAL;
BEGIN
    UPDATE public.accounts SET credits = credits + p_amount WHERE id = p_account_id
    RETURNING credits INTO v_new_balance;

    INSERT INTO public.credit_transactions (account_id, amount, type, reference_id, description, balance_after)
    VALUES (p_account_id, p_amount, p_type, p_reference_id, p_description, v_new_balance);

    RETURN jsonb_build_object('success', true, 'balance', v_new_balance, 'added', p_amount);
END;
$$ LANGUAGE plpgsql;

-- ===== 006_account_on_signup.sql =====
-- 006_account_on_signup.sql
-- Create an accounts row automatically when a user signs up via Supabase Auth.

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER AS $$
BEGIN
    INSERT INTO public.accounts (auth_user_id, email)
    VALUES (NEW.id, NEW.email)
    ON CONFLICT (auth_user_id) DO NOTHING;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
    AFTER INSERT ON auth.users
    FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- Backfill users created before this trigger existed
INSERT INTO public.accounts (auth_user_id, email)
SELECT id, email FROM auth.users
ON CONFLICT (auth_user_id) DO NOTHING;

-- ===== 007_account_region.sql =====
-- 007_account_region.sql
-- Store the region picked at signup; the web app uses it to default the language.

ALTER TABLE public.accounts ADD COLUMN IF NOT EXISTS region TEXT DEFAULT '';

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER AS $$
BEGIN
    INSERT INTO public.accounts (auth_user_id, email, region)
    VALUES (NEW.id, NEW.email, COALESCE(NEW.raw_user_meta_data->>'region', ''))
    ON CONFLICT (auth_user_id) DO NOTHING;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- ===== 008_calls_web_and_provider.sql =====
-- 008_calls_web_and_provider.sql
-- Dashboard test calls are stored too ("web" direction), and phone calls keep
-- the telephony provider's call id so status callbacks can be matched.

ALTER TABLE public.calls DROP CONSTRAINT IF EXISTS calls_direction_check;
ALTER TABLE public.calls
    ADD CONSTRAINT calls_direction_check CHECK (direction IN ('outbound','inbound','web'));

ALTER TABLE public.calls ADD COLUMN IF NOT EXISTS provider TEXT DEFAULT '';
ALTER TABLE public.calls ADD COLUMN IF NOT EXISTS provider_call_sid TEXT DEFAULT '';
CREATE INDEX IF NOT EXISTS idx_calls_provider_sid ON public.calls(provider_call_sid);

-- ===== 009_account_deletion_and_retention.sql =====
-- Right to delete + data retention.
-- Most child tables reference accounts without ON DELETE CASCADE, so deletion is done in order here.
-- Called only by the API (service role) after the user re-authenticates.

CREATE OR REPLACE FUNCTION public.delete_account_data(p_account_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    DELETE FROM public.campaign_contacts
        WHERE campaign_id IN (SELECT id FROM public.campaigns WHERE account_id = p_account_id);
    DELETE FROM public.leads WHERE account_id = p_account_id;
    DELETE FROM public.credit_transactions WHERE account_id = p_account_id;
    DELETE FROM public.api_keys WHERE account_id = p_account_id;
    DELETE FROM public.phone_numbers WHERE account_id = p_account_id;
    DELETE FROM public.campaigns WHERE account_id = p_account_id;
    DELETE FROM public.calls WHERE account_id = p_account_id;
    DELETE FROM public.employees WHERE account_id = p_account_id;
    DELETE FROM public.accounts WHERE id = p_account_id;
END;
$$;

-- Retention: call transcripts and recordings older than p_days are wiped; billing rows are kept for accounting.
CREATE OR REPLACE FUNCTION public.purge_old_call_content(p_days INTEGER DEFAULT 180)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    n INTEGER;
BEGIN
    UPDATE public.calls
       SET transcript = '[]'::jsonb, summary = ''
     WHERE created_at < now() - make_interval(days => p_days)
       AND (transcript IS DISTINCT FROM '[]'::jsonb OR COALESCE(summary, '') <> '');
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END;
$$;

-- Only the service role may run these
REVOKE ALL ON FUNCTION public.delete_account_data(UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.purge_old_call_content(INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.delete_account_data(UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.purge_old_call_content(INTEGER) TO service_role;

-- ===== 010_newsletter.sql =====
-- Newsletter sign-ups from the website footer.
-- Written only by the API (service role). RLS is on with no policies, so the browser keys can never read or write it.

CREATE TABLE IF NOT EXISTS public.newsletter_subscribers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email TEXT NOT NULL UNIQUE,  -- the API stores it lower-cased
    created_at TIMESTAMPTZ DEFAULT now()
);

ALTER TABLE public.newsletter_subscribers ENABLE ROW LEVEL SECURITY;

-- ===== 011_lock_client_writes.sql =====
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

