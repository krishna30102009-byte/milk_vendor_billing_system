-- ==============================================================================
-- MilkBill Dairy Manager - Database Schema & Security Definition
-- PostgreSQL Schema with Row Level Security (RLS) for Multi-Tenant Vendor Isolation
-- ==============================================================================

CREATE TABLE public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  shop_name text NOT NULL DEFAULT 'My Dairy',
  phone text,
  address text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE ON public.profiles TO authenticated;
GRANT ALL ON public.profiles TO service_role;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
CREATE POLICY profiles_select_own ON public.profiles FOR SELECT TO authenticated USING (id = (SELECT auth.uid()));
CREATE POLICY profiles_insert_own ON public.profiles FOR INSERT TO authenticated WITH CHECK (id = (SELECT auth.uid()));
CREATE POLICY profiles_update_own ON public.profiles FOR UPDATE TO authenticated USING (id = (SELECT auth.uid())) WITH CHECK (id = (SELECT auth.uid()));

CREATE OR REPLACE FUNCTION public.handle_new_user_profile()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  INSERT INTO public.profiles (id, shop_name, phone, address)
  VALUES (
    NEW.id,
    COALESCE(NULLIF(BTRIM(NEW.raw_user_meta_data ->> 'shop_name'), ''), 'My Dairy'),
    NULLIF(BTRIM(NEW.raw_user_meta_data ->> 'phone'), ''),
    COALESCE(NULLIF(BTRIM(NEW.raw_user_meta_data ->> 'address'), ''), '')
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.handle_new_user_profile() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER on_auth_user_created_create_profile
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user_profile();

CREATE TABLE public.customers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vendor_id uuid NOT NULL,
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 120),
  phone text NOT NULL DEFAULT '',
  address text NOT NULL DEFAULT '',
  milk_type text NOT NULL CHECK (milk_type IN ('cow', 'buffalo')),
  default_quantity numeric(8,3) NOT NULL DEFAULT 1.000 CHECK (default_quantity >= 0),
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (id, vendor_id)
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.customers TO authenticated;
GRANT ALL ON public.customers TO service_role;
ALTER TABLE public.customers ENABLE ROW LEVEL SECURITY;
CREATE POLICY customers_select_own ON public.customers FOR SELECT TO authenticated USING (vendor_id = (SELECT auth.uid()));
CREATE POLICY customers_insert_own ON public.customers FOR INSERT TO authenticated WITH CHECK (vendor_id = (SELECT auth.uid()));
CREATE POLICY customers_update_own ON public.customers FOR UPDATE TO authenticated USING (vendor_id = (SELECT auth.uid())) WITH CHECK (vendor_id = (SELECT auth.uid()));
CREATE POLICY customers_delete_own ON public.customers FOR DELETE TO authenticated USING (vendor_id = (SELECT auth.uid()));
CREATE INDEX customers_vendor_active_created_idx ON public.customers (vendor_id, is_active, created_at DESC);

CREATE TABLE public.milk_rates (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vendor_id uuid NOT NULL,
  milk_type text NOT NULL CHECK (milk_type IN ('cow', 'buffalo')),
  rate_per_liter numeric(12,2) NOT NULL CHECK (rate_per_liter > 0),
  effective_from date NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (vendor_id, milk_type, effective_from)
);
GRANT SELECT, INSERT ON public.milk_rates TO authenticated;
GRANT ALL ON public.milk_rates TO service_role;
ALTER TABLE public.milk_rates ENABLE ROW LEVEL SECURITY;
CREATE POLICY milk_rates_select_own ON public.milk_rates FOR SELECT TO authenticated USING (vendor_id = (SELECT auth.uid()));
CREATE POLICY milk_rates_insert_own ON public.milk_rates FOR INSERT TO authenticated WITH CHECK (vendor_id = (SELECT auth.uid()));
CREATE INDEX milk_rates_vendor_type_effective_idx ON public.milk_rates (vendor_id, milk_type, effective_from DESC);

CREATE OR REPLACE FUNCTION public.reject_milk_rate_mutation()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
  RAISE EXCEPTION 'Milk rate history is immutable; insert a new effective-dated rate instead.';
END;
$function$;
REVOKE ALL ON FUNCTION public.reject_milk_rate_mutation() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER milk_rates_are_immutable
  BEFORE UPDATE OR DELETE ON public.milk_rates
  FOR EACH ROW EXECUTE FUNCTION public.reject_milk_rate_mutation();

CREATE TABLE public.daily_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vendor_id uuid NOT NULL,
  customer_id uuid NOT NULL,
  entry_date date NOT NULL,
  shift text NOT NULL CHECK (shift IN ('morning', 'evening', 'full_day')),
  quantity numeric(8,3),
  rate_per_liter numeric(12,2),
  status text NOT NULL DEFAULT 'unrecorded' CHECK (status IN ('recorded', 'zero', 'closed', 'unrecorded')),
  notes text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT daily_entries_customer_vendor_fk FOREIGN KEY (customer_id, vendor_id)
    REFERENCES public.customers (id, vendor_id) ON DELETE CASCADE,
  CONSTRAINT daily_entries_state_values_ck CHECK (
    (status = 'recorded' AND quantity IS NOT NULL AND quantity > 0 AND rate_per_liter IS NOT NULL AND rate_per_liter > 0)
    OR (status = 'zero' AND quantity = 0 AND rate_per_liter IS NOT NULL AND rate_per_liter > 0)
    OR (status IN ('closed', 'unrecorded') AND quantity IS NULL AND rate_per_liter IS NULL)
  ),
  UNIQUE (vendor_id, customer_id, entry_date, shift)
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.daily_entries TO authenticated;
GRANT ALL ON public.daily_entries TO service_role;
ALTER TABLE public.daily_entries ENABLE ROW LEVEL SECURITY;
CREATE POLICY daily_entries_select_own ON public.daily_entries FOR SELECT TO authenticated USING (vendor_id = (SELECT auth.uid()));
CREATE POLICY daily_entries_insert_own ON public.daily_entries FOR INSERT TO authenticated WITH CHECK (vendor_id = (SELECT auth.uid()));
CREATE POLICY daily_entries_update_own ON public.daily_entries FOR UPDATE TO authenticated USING (vendor_id = (SELECT auth.uid())) WITH CHECK (vendor_id = (SELECT auth.uid()));
CREATE POLICY daily_entries_delete_own ON public.daily_entries FOR DELETE TO authenticated USING (vendor_id = (SELECT auth.uid()));
CREATE INDEX daily_entries_customer_vendor_idx ON public.daily_entries (customer_id, vendor_id);
CREATE INDEX daily_entries_vendor_date_idx ON public.daily_entries (vendor_id, entry_date DESC, customer_id);

CREATE OR REPLACE FUNCTION public.set_daily_entry_rate_snapshot()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
DECLARE
  v_milk_type text;
  v_rate numeric(12,2);
BEGIN
  IF NEW.status IN ('closed', 'unrecorded') THEN
    NEW.quantity := NULL;
    NEW.rate_per_liter := NULL;
    RETURN NEW;
  END IF;

  SELECT c.milk_type INTO v_milk_type
  FROM public.customers AS c
  WHERE c.id = NEW.customer_id AND c.vendor_id = NEW.vendor_id;
  IF v_milk_type IS NULL THEN
    RAISE EXCEPTION 'Customer must belong to this vendor.';
  END IF;

  SELECT r.rate_per_liter INTO v_rate
  FROM public.milk_rates AS r
  WHERE r.vendor_id = NEW.vendor_id
    AND r.milk_type = v_milk_type
    AND r.effective_from <= NEW.entry_date
  ORDER BY r.effective_from DESC
  LIMIT 1;
  IF v_rate IS NULL THEN
    RAISE EXCEPTION 'No milk rate exists for this type and delivery date.';
  END IF;

  NEW.rate_per_liter := v_rate;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.set_daily_entry_rate_snapshot() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER daily_entries_snapshot_rate
  BEFORE INSERT OR UPDATE OF customer_id, vendor_id, entry_date, quantity, status
  ON public.daily_entries
  FOR EACH ROW EXECUTE FUNCTION public.set_daily_entry_rate_snapshot();

CREATE TABLE public.payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vendor_id uuid NOT NULL,
  customer_id uuid NOT NULL,
  payment_date date NOT NULL DEFAULT CURRENT_DATE,
  amount numeric(12,2) NOT NULL CHECK (amount > 0),
  payment_mode text NOT NULL CHECK (payment_mode IN ('cash', 'upi', 'bank_transfer')),
  notes text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT payments_customer_vendor_fk FOREIGN KEY (customer_id, vendor_id)
    REFERENCES public.customers (id, vendor_id) ON DELETE CASCADE
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.payments TO authenticated;
GRANT ALL ON public.payments TO service_role;
ALTER TABLE public.payments ENABLE ROW LEVEL SECURITY;
CREATE POLICY payments_select_own ON public.payments FOR SELECT TO authenticated USING (vendor_id = (SELECT auth.uid()));
CREATE POLICY payments_insert_own ON public.payments FOR INSERT TO authenticated WITH CHECK (vendor_id = (SELECT auth.uid()));
CREATE POLICY payments_update_own ON public.payments FOR UPDATE TO authenticated USING (vendor_id = (SELECT auth.uid())) WITH CHECK (vendor_id = (SELECT auth.uid()));
CREATE POLICY payments_delete_own ON public.payments FOR DELETE TO authenticated USING (vendor_id = (SELECT auth.uid()));
CREATE INDEX payments_customer_vendor_idx ON public.payments (customer_id, vendor_id);
CREATE INDEX payments_vendor_date_idx ON public.payments (vendor_id, payment_date DESC);

CREATE TABLE public.monthly_bills (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vendor_id uuid NOT NULL,
  customer_id uuid NOT NULL,
  billing_month integer NOT NULL CHECK (billing_month BETWEEN 1 AND 12),
  billing_year integer NOT NULL CHECK (billing_year BETWEEN 2000 AND 9999),
  total_liters numeric(10,3) NOT NULL DEFAULT 0 CHECK (total_liters >= 0),
  milk_amount numeric(12,2) NOT NULL DEFAULT 0 CHECK (milk_amount >= 0),
  previous_balance numeric(12,2) NOT NULL DEFAULT 0 CHECK (previous_balance >= 0),
  payments_received numeric(12,2) NOT NULL DEFAULT 0 CHECK (payments_received >= 0),
  balance_due numeric(12,2) NOT NULL DEFAULT 0 CHECK (balance_due >= 0),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'finalized', 'paid', 'partial', 'pending')),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT monthly_bills_customer_vendor_fk FOREIGN KEY (customer_id, vendor_id)
    REFERENCES public.customers (id, vendor_id) ON DELETE CASCADE,
  CONSTRAINT monthly_bills_balance_math_ck CHECK (balance_due = milk_amount + previous_balance - payments_received),
  CONSTRAINT monthly_bills_status_balance_ck CHECK (
    (status = 'paid' AND balance_due = 0)
    OR (status = 'partial' AND balance_due > 0 AND payments_received > 0)
    OR (status = 'pending' AND balance_due > 0 AND payments_received = 0)
    OR status IN ('draft', 'finalized')
  ),
  UNIQUE (vendor_id, customer_id, billing_year, billing_month)
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.monthly_bills TO authenticated;
GRANT ALL ON public.monthly_bills TO service_role;
ALTER TABLE public.monthly_bills ENABLE ROW LEVEL SECURITY;
CREATE POLICY monthly_bills_select_own ON public.monthly_bills FOR SELECT TO authenticated USING (vendor_id = (SELECT auth.uid()));
CREATE POLICY monthly_bills_insert_own ON public.monthly_bills FOR INSERT TO authenticated WITH CHECK (vendor_id = (SELECT auth.uid()));
CREATE POLICY monthly_bills_update_own ON public.monthly_bills FOR UPDATE TO authenticated USING (vendor_id = (SELECT auth.uid())) WITH CHECK (vendor_id = (SELECT auth.uid()));
CREATE POLICY monthly_bills_delete_own ON public.monthly_bills FOR DELETE TO authenticated USING (vendor_id = (SELECT auth.uid()));
CREATE INDEX monthly_bills_customer_vendor_idx ON public.monthly_bills (customer_id, vendor_id);

-- Demo fixture rows use a reserved vendor UUID. They are never exposed to another vendor by RLS;
-- the optional sample-data action inserts equivalent rows under the signed-in vendor's own UUID.
INSERT INTO public.customers (id, vendor_id, name, phone, address, milk_type, default_quantity, is_active)
VALUES
  ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 'Ramesh Patel', '+91 98765 43210', '12 Lake View Road', 'buffalo', 2.000, true),
  ('20000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000001', 'Sunita Shah', '+91 98765 43211', '8 Market Street', 'cow', 1.500, true),
  ('20000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000001', 'Mahesh Verma', '+91 98765 43212', '44 Station Road', 'buffalo', 2.500, true);

INSERT INTO public.milk_rates (id, vendor_id, milk_type, rate_per_liter, effective_from)
VALUES
  ('30000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 'buffalo', 70.00, DATE '2026-01-01'),
  ('30000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000001', 'cow', 56.00, DATE '2026-01-01');

INSERT INTO public.daily_entries (id, vendor_id, customer_id, entry_date, shift, quantity, status, notes)
VALUES
  ('40000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', DATE '2026-11-29', 'morning', 2.000, 'recorded', ''),
  ('40000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', DATE '2026-11-28', 'morning', 2.000, 'recorded', ''),
  ('40000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', DATE '2026-11-28', 'evening', 0, 'zero', 'Customer paused delivery'),
  ('40000000-0000-4000-8000-000000000004', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000002', DATE '2026-11-29', 'morning', 1.500, 'recorded', ''),
  ('40000000-0000-4000-8000-000000000005', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000002', DATE '2026-11-28', 'evening', 0, 'zero', ''),
  ('40000000-0000-4000-8000-000000000006', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000003', DATE '2026-11-29', 'morning', NULL, 'unrecorded', 'Awaiting entry'),
  ('40000000-0000-4000-8000-000000000007', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000003', DATE '2026-11-28', 'full_day', NULL, 'closed', 'Dairy closed');

INSERT INTO public.payments (id, vendor_id, customer_id, payment_date, amount, payment_mode, notes)
VALUES
  ('50000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', DATE '2026-10-12', 1000.00, 'upi', 'October part payment'),
  ('50000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000002', DATE '2026-10-28', 2352.00, 'cash', 'October settled');

INSERT INTO public.monthly_bills (id, vendor_id, customer_id, billing_month, billing_year, total_liters, milk_amount, previous_balance, payments_received, balance_due, status)
VALUES
  ('60000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 10, 2026, 60.000, 4200.00, 1000.00, 1000.00, 4200.00, 'partial'),
  ('60000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000002', 10, 2026, 42.000, 2352.00, 0.00, 2352.00, 0.00, 'paid'),
  ('60000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000003', 10, 2026, 55.000, 3850.00, 450.00, 0.00, 4300.00, 'pending'),
  ('60000000-0000-4000-8000-000000000004', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 11, 2026, 4.000, 280.00, 4200.00, 0.00, 4480.00, 'draft'),
  ('60000000-0000-4000-8000-000000000005', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000002', 9, 2026, 31.000, 1736.00, 0.00, 0.00, 1736.00, 'finalized');

-- Vendor Default Rate Seeding Trigger
CREATE OR REPLACE FUNCTION public.seed_default_milk_rates_for_vendor()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  INSERT INTO public.milk_rates (vendor_id, milk_type, rate_per_liter, effective_from)
  VALUES
    (NEW.id, 'buffalo', 70.00, CURRENT_DATE),
    (NEW.id, 'cow', 56.00, CURRENT_DATE)
  ON CONFLICT (vendor_id, milk_type, effective_from) DO NOTHING;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.seed_default_milk_rates_for_vendor() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER profiles_seed_default_milk_rates
  AFTER INSERT ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.seed_default_milk_rates_for_vendor();
