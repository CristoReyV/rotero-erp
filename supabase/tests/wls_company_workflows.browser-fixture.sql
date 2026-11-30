-- Use only in the disposable PostgreSQL container backing the Chromium test.
\set ON_ERROR_STOP on
\if :{?wls_disposable}
\else
 \echo 'Use a disposable local database and explicitly provide wls_disposable.'
 \quit 3
\endif
\getenv wls_browser_password WLS_LOCAL_TEST_PASSWORD
BEGIN;
SELECT set_config('wls.browser_password',:'wls_browser_password',true) IS NOT NULL;
DO $$
BEGIN
 IF inet_server_addr() IS NOT NULL OR length(current_setting('wls.browser_password'))<10
  OR EXISTS(SELECT FROM public.tenants WHERE slug='wls-v21-e2e')
 THEN RAISE EXCEPTION 'local disposable fixture required'; END IF;
END $$;

SET LOCAL ROLE rotero_company_access_owner;
GRANT INSERT,SELECT ON public.companies,public.membership_company_access,public.membership_company_capabilities,
 private.financial_principal_bindings TO postgres;
SET LOCAL ROLE rotero_operations_read_owner;
GRANT INSERT,SELECT ON private.operation_company_classification_events TO postgres;
RESET ROLE;
DO $$
DECLARE
 t uuid:='80000000-0000-4000-8000-000000000001';
 a uuid:='80000000-0000-4000-8000-000000000010'; b uuid:='80000000-0000-4000-8000-000000000020';
 ua uuid:='80000000-0000-4000-8000-000000000011'; ub uuid:='80000000-0000-4000-8000-000000000021';
 operator_a uuid:='80000000-0000-4000-8000-000000000039';
 customer uuid:='80000000-0000-4000-8000-000000000030';
 row_company record; evidence uuid; binding uuid;
BEGIN
 INSERT INTO public.tenants(id,name,slug) VALUES(t,'WLS Synthetic V2.1','wls-v21-e2e');
 INSERT INTO auth.users(id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,
  raw_app_meta_data,raw_user_meta_data,created_at,updated_at,confirmation_token,recovery_token,
  email_change,email_change_token_new,email_change_token_current)
 SELECT id,'00000000-0000-0000-0000-000000000000','authenticated','authenticated',email,
  extensions.crypt(current_setting('wls.browser_password'),extensions.gen_salt('bf')),now(),
  '{"provider":"email","providers":["email"]}','{}',now(),now(),'','','','',''
 FROM (VALUES(ua,'local-a@example.test'),(ub,'local-b@example.test'),(operator_a,'local-operator@example.test')) people(id,email);
 INSERT INTO public.memberships(tenant_id,user_id,role) VALUES(t,ua,'admin'),(t,ub,'admin'),(t,operator_a,'operator');
 INSERT INTO public.companies(id,tenant_id,display_name,legal_name,rfc_normalized,status)
 VALUES(a,t,'Empresa QA A','Empresa QA A','AAA010101QA1','active'),(b,t,'Empresa QA B','Empresa QA B','BBB010101QB2','active');
 INSERT INTO private.delivery_tenant_cutovers(tenant_id,enabled,approval_reference,approved_by)
 VALUES(t,true,'synthetic only',ua);
 INSERT INTO public.customers(id,tenant_id,display_name,tax_id) VALUES(customer,t,'Cliente QA','CCC010101QC3');
 FOR row_company IN SELECT * FROM (VALUES
  (a,ua,'QA-BASE-A','80000000-0000-4000-8000-000000000012'::uuid),
  (b,ub,'QA-BASE-B','80000000-0000-4000-8000-000000000022'::uuid)
 ) entries(company,person,reference,operation) LOOP
  INSERT INTO public.membership_company_access(tenant_id,user_id,company_id,granted_by)
  VALUES(t,row_company.person,row_company.company,ua);
  INSERT INTO public.membership_company_capabilities(tenant_id,user_id,company_id,capability_code,approval_reference,granted_by)
  SELECT t,row_company.person,row_company.company,cap,'synthetic only',ua FROM unnest(ARRAY[
   'operations.read','operations.capture','pipeline.read','pipeline.write','pipeline.approve','claims.read','claims.write',
   'inventory.read','inventory.write','customs.read','customs.write']) caps(cap);
  INSERT INTO public.operations(id,tenant_id,customer_id,reference_code,status)
  VALUES(row_company.operation,t,customer,row_company.reference,'planned');
  INSERT INTO private.operation_company_classification_events(tenant_id,operation_id,company_id,decision,evidence_kind,evidence_reference,recorded_by)
  VALUES(t,row_company.operation,row_company.company,'resolved','verified_source_record','synthetic only',ua) RETURNING id INTO evidence;
  UPDATE public.operations SET company_id=row_company.company,company_classification_status='resolved',
   company_classification_event_id=evidence WHERE id=row_company.operation;
 END LOOP;
 INSERT INTO private.financial_principal_bindings(tenant_id,user_id,principal_code,identity_kind,identity_issuer,approval_reference,verified_by,verified_at)
 VALUES(t,ua,'approved_financial_01','verified_human','https://synthetic-access.invalid/auth/v1','synthetic only',ua,now()-interval '1 minute')
 RETURNING id INTO binding;
 INSERT INTO public.membership_company_capabilities(tenant_id,user_id,company_id,capability_code,financial_binding_id,approval_reference,granted_by)
 VALUES(t,ua,a,'financial.full.read',binding,'synthetic only',ua),(t,ua,a,'finance.write',NULL,'synthetic only',ua);
 INSERT INTO public.membership_company_access(tenant_id,user_id,company_id,granted_by) VALUES(t,operator_a,a,ua);
 INSERT INTO public.membership_company_capabilities(tenant_id,user_id,company_id,capability_code,approval_reference,granted_by)
 SELECT t,operator_a,a,cap,'synthetic only',ua FROM unnest(ARRAY['operations.read','inventory.read','pipeline.read','claims.read']) caps(cap);
END $$;
COMMIT;
NOTIFY pgrst, 'reload schema';
