-- Transactional exercise of the production worker with synthetic cases, no provider I/O.
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL ROLE rotero_company_access_owner;
GRANT SELECT,INSERT ON public.companies,public.membership_company_access,public.membership_company_capabilities,
 private.financial_principal_bindings TO postgres;
SET LOCAL ROLE rotero_finance_scope_owner;
GRANT SELECT,INSERT ON private.billing_documents_company_evidence,private.finance_invoices_company_evidence TO postgres;
RESET ROLE;

CREATE FUNCTION pg_temp.fixture(name text,value uuid) RETURNS void LANGUAGE plpgsql AS $$
BEGIN PERFORM set_config('wls.fiscal_test.'||name,value::text,true); END $$;
CREATE FUNCTION pg_temp.id(name text) RETURNS uuid LANGUAGE sql AS $$
 SELECT current_setting('wls.fiscal_test.'||name)::uuid
$$;
CREATE FUNCTION pg_temp.ok(value boolean,description text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF value IS DISTINCT FROM true THEN RAISE EXCEPTION 'assertion: %',description; END IF; END $$;
CREATE FUNCTION pg_temp.worker(name text,action text,args jsonb DEFAULT '{}'::jsonb) RETURNS jsonb LANGUAGE sql AS $$
 SELECT public.rpc_wls_fiscal_production_work(pg_temp.id('tenant'),pg_temp.id('company'),pg_temp.id(name),pg_temp.id('actor'),
  'https://fiscal.test.invalid/auth/v1',action,args)
$$;

DO $$
DECLARE
 t uuid; a uuid; b uuid; customer uuid; doc uuid; cfdi uuid; e uuid; binding uuid;
 actor uuid:=gen_random_uuid(); denied uuid:=gen_random_uuid(); ref text; prior_uuid text:='10101010-0000-4000-8000-000000000000';
BEGIN
 INSERT INTO public.tenants(name,slug) VALUES('Synthetic fiscal worker','wls-fiscal-test') RETURNING id INTO t;
 INSERT INTO auth.users(id,email) VALUES(actor,actor||'@example.test'),(denied,denied||'@example.test');
 INSERT INTO public.memberships(tenant_id,user_id,role) VALUES(t,actor,'finance'),(t,denied,'finance');
 INSERT INTO public.companies(tenant_id,display_name,legal_name,rfc_normalized,status)
 VALUES(t,'Issuer A','Issuer A','AAA010101WA1','active') RETURNING id INTO a;
 INSERT INTO public.companies(tenant_id,display_name,legal_name,rfc_normalized,status)
 VALUES(t,'Issuer B','Issuer B','BBB010101WB1','active') RETURNING id INTO b;
 INSERT INTO private.delivery_tenant_cutovers(tenant_id,enabled,approval_reference,approved_by)
 VALUES(t,true,'synthetic evidence',actor);
 INSERT INTO public.membership_company_access(tenant_id,user_id,company_id,granted_by)
 VALUES(t,actor,a,actor),(t,denied,b,actor);
 INSERT INTO private.financial_principal_bindings(tenant_id,user_id,principal_code,identity_kind,identity_issuer,approval_reference,verified_by,verified_at)
 VALUES(t,actor,'approved_financial_01','verified_human','https://fiscal.test.invalid/auth/v1','synthetic evidence',actor,now()-interval '5 minutes')
 RETURNING id INTO binding;
 INSERT INTO public.membership_company_capabilities(tenant_id,user_id,company_id,capability_code,financial_binding_id,approval_reference,granted_by)
 SELECT t,actor,a,cap,CASE WHEN cap='financial.full.read' THEN binding END,'synthetic evidence',actor
 FROM unnest(ARRAY['financial.full.read','fiscal.issue','fiscal.read','fiscal.cancel','fiscal.payment']) v(cap);
 INSERT INTO public.customers(tenant_id,display_name,tax_id) VALUES(t,'Receiver','CCC010101WC1') RETURNING id INTO customer;
 INSERT INTO private.wls_facturama_issuers(tenant_id,company_id,issuer_rfc,legal_name,fiscal_regime,expedition_place,
  income_series,payment_series,secret_prefix,approval_reference)
 VALUES(t,a,'AAA010101WA1','Issuer A','601','42501','ING','PMT','FACTURAMA_PROD_TEST','synthetic only');

 FOREACH ref IN ARRAY ARRAY['original','second','replacement'] LOOP
  INSERT INTO public.billing_cfdis(tenant_id,rfc_emisor,rfc_receptor,total,subtotal)
  VALUES(t,'AAA010101WA1','CCC010101WC1',116,100) RETURNING id INTO cfdi;
  INSERT INTO private.delivery_classification_events(tenant_id,entity_table,entity_id,company_id,evidence_reference,recorded_by)
  VALUES(t,'billing_cfdis',cfdi,a,'synthetic fiscal case',actor) RETURNING id INTO e;
  UPDATE public.billing_cfdis SET company_id=a,company_classification_status='resolved',company_classification_event_id=e WHERE id=cfdi;
  INSERT INTO public.billing_documents(tenant_id,document_direction,document_type,status,customer_id,linked_cfdi_id,subtotal,total)
  VALUES(t,'ingreso','cfdi_ingreso','ready_for_api',customer,cfdi,100,116) RETURNING id INTO doc;
  INSERT INTO private.billing_documents_company_evidence(tenant_id,entity_id,company_id,decision,evidence_kind,evidence_reference,recorded_by)
  VALUES(t,doc,a,'resolved','verified_source_record','synthetic fiscal case',actor) RETURNING id INTO e;
  UPDATE public.billing_documents SET company_id=a,company_classification_status='resolved',company_classification_event_id=e WHERE id=doc;
  INSERT INTO private.wls_facturama_approvals(cfdi_id,tenant_id,company_id,issuer_rfc,approval_reference,approved_by,approved_until,provider_payload)
  VALUES(cfdi,t,a,'AAA010101WA1','synthetic fiscal case',actor,now()+interval '20 minutes',
   '{"Issuer":{"Rfc":"AAA010101WA1"},"Receiver":{"Rfc":"CCC010101WC1"},"CfdiType":"I","Serie":"ING","Items":[{"Total":116}]}'::jsonb
   || CASE WHEN ref='original' THEN '{"Folio":"70"}'::jsonb WHEN ref='second' THEN '{"Folio":"72"}'::jsonb ELSE
    jsonb_build_object('Folio','71','Relations',jsonb_build_object('Type','04','Cfdis',jsonb_build_array(jsonb_build_object('Uuid',prior_uuid)))) END);
  PERFORM pg_temp.fixture(ref,cfdi);
 END LOOP;
 PERFORM pg_temp.fixture('actor',actor); PERFORM pg_temp.fixture('other',denied);
 PERFORM pg_temp.fixture('tenant',t); PERFORM pg_temp.fixture('company',a);
END $$;

DO $$
BEGIN
 PERFORM pg_temp.worker('original','issue');
 RAISE EXCEPTION 'inactive issuer was authorized';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END $$;
UPDATE private.wls_facturama_issuers SET enabled=true WHERE tenant_id=pg_temp.id('tenant');
DO $$
BEGIN
 PERFORM public.rpc_wls_fiscal_production_work(pg_temp.id('tenant'),pg_temp.id('company'),pg_temp.id('original'),pg_temp.id('other'),
  'https://fiscal.test.invalid/auth/v1','issue');
 RAISE EXCEPTION 'finance without scope was granted access';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END $$;

SELECT pg_temp.ok(pg_temp.worker('replacement','issue')->>'error'='fiscal_substitution_mismatch','replacement waits for original');
DO $$
DECLARE
 ref text; worker_lease jsonb; path text; remote uuid; doc uuid; provider text;
BEGIN
 FOREACH ref IN ARRAY ARRAY['original','second','replacement'] LOOP
  doc:=pg_temp.id(ref);
  provider:='synthetic-wls-'||ref||'-'||doc;
  remote:=CASE ref WHEN 'original' THEN '10101010-0000-4000-8000-000000000000'::uuid
   WHEN 'second' THEN '30303030-0000-4000-8000-000000000000'::uuid ELSE '20202020-0000-4000-8000-000000000000'::uuid END;
  worker_lease:=pg_temp.worker(ref,'issue');
  PERFORM pg_temp.ok((worker_lease->>'send_remote')::boolean,'first issue claims one send');
  PERFORM pg_temp.ok((pg_temp.worker(ref,'issue')->>'busy')::boolean,'duplicate cannot send in flight');
  PERFORM pg_temp.worker(ref,'release',jsonb_build_object('lease',worker_lease->>'lease'));
  worker_lease:=pg_temp.worker(ref,'status');
  PERFORM pg_temp.ok((worker_lease->>'send_remote')::boolean=false,'status cannot send');
  PERFORM pg_temp.ok((pg_temp.worker(ref,'identified',jsonb_build_object('lease',worker_lease->>'lease','provider_id',provider))->>'ok')::boolean,
    'provider identity persisted before artifact');
  path:=pg_temp.id('tenant')||'/billing_cfdi/'||doc||'/fiscal-production/invoice.xml';
  INSERT INTO storage.objects(bucket_id,name) VALUES('tenant-documents',path);
  PERFORM pg_temp.ok((pg_temp.worker(ref,'verified',jsonb_build_object('lease',worker_lease->>'lease',
    'provider_id',provider,'path',path,'sha256',repeat('a',64),'bytes',150,
    'uuid',remote,'stamped_at','2026-11-30T12:00:00'))->>'ok')::boolean,'verified artifact persisted');
  PERFORM pg_temp.ok(pg_temp.worker(ref,'issue')->>'status'='stamped','retry returns final status');
 END LOOP;
END $$;
SELECT pg_temp.ok((SELECT count(*)=3 FROM public.billing_cfdis c JOIN public.document_files f ON f.id=c.xml_document_file_id
 WHERE c.tenant_id=pg_temp.id('tenant') AND c.fiscal_status='stamped' AND f.access_class='financial'
   AND f.company_id=pg_temp.id('company')),'income XML links are private and canonical');

DO $$
DECLARE
 t uuid:=pg_temp.id('tenant'); a uuid:=pg_temp.id('company'); actor uuid:=pg_temp.id('actor');
 rep uuid; e uuid; d record; ar uuid; p uuid; doc uuid;
 paid_at timestamptz:='2026-11-30T12:00:00'::timestamp AT TIME ZONE 'America/Mexico_City';
 draft jsonb:='{"Issuer":{"Rfc":"AAA010101WA1"},"Receiver":{"Rfc":"CCC010101WC1"},"CfdiType":"P","Serie":"PMT","Folio":"5","Complemento":{"Payments":[{"Date":"2026-11-30T12:00:00","RelatedDocuments":[{"Uuid":"10101010-0000-4000-8000-000000000000","PartialityNumber":1,"AmountPaid":58,"PreviousBalanceAmount":116,"ImpSaldoInsoluto":58},{"Uuid":"30303030-0000-4000-8000-000000000000","PartialityNumber":1,"AmountPaid":29,"PreviousBalanceAmount":116,"ImpSaldoInsoluto":87}]}]}}';
 grant_result jsonb; path text;
BEGIN
 INSERT INTO public.billing_cfdis(tenant_id,rfc_emisor,rfc_receptor,has_complemento_pago)
 VALUES(t,'AAA010101WA1','CCC010101WC1',true) RETURNING id INTO rep;
 INSERT INTO private.delivery_classification_events(tenant_id,entity_table,entity_id,company_id,evidence_reference,recorded_by)
 VALUES(t,'billing_cfdis',rep,a,'synthetic only',actor) RETURNING id INTO e;
 UPDATE public.billing_cfdis SET company_id=a,company_classification_status='resolved',company_classification_event_id=e WHERE id=rep;
 INSERT INTO private.wls_facturama_approvals(cfdi_id,tenant_id,company_id,issuer_rfc,approval_reference,approved_by,approved_until,provider_payload)
 VALUES(rep,t,a,'AAA010101WA1','synthetic only',actor,now()+interval '10 minutes',draft);
 PERFORM pg_temp.fixture('rep',rep);
 PERFORM pg_temp.ok(pg_temp.worker('rep','issue')->>'error'='pmt_reservation_required','REP requires reserved PMT');
 INSERT INTO private.wls_pmt_series(tenant_id,company_id,issuer_rfc,serie,next_folio,approval_reference)
 VALUES(t,a,'AAA010101WA1','PMT',5,'synthetic only');
 PERFORM private.wls_reserve_pmt_folio(t,a,rep,gen_random_uuid(),'PMT',encode(sha256(convert_to((draft-'Folio')::text,'UTF8')),'hex'));
 PERFORM pg_temp.ok(pg_temp.worker('rep','issue')->>'error'='fiscal_payment_not_reconciled','REP requires actual registered applications');
 FOR d IN SELECT * FROM (VALUES (pg_temp.id('original'),58),(pg_temp.id('second'),29)) AS source(id,amount)
 LOOP
  SELECT b.id INTO doc FROM public.billing_documents b WHERE b.linked_cfdi_id=d.id;
  INSERT INTO public.finance_invoices(tenant_id,direction,counterparty_name,amount,currency,linked_cfdi_id,billing_document_id)
  VALUES(t,'ar','Synthetic customer',116,'MXN',d.id,doc) RETURNING id INTO ar;
  INSERT INTO private.finance_invoices_company_evidence(tenant_id,entity_id,company_id,decision,evidence_kind,evidence_reference,recorded_by)
  VALUES(t,ar,a,'resolved','verified_source_record','synthetic only',actor) RETURNING id INTO e;
  UPDATE public.finance_invoices SET company_id=a,company_classification_status='resolved',company_classification_event_id=e WHERE id=ar;
  INSERT INTO public.finance_payments(tenant_id,invoice_id,amount,paid_at,method,currency,created_by)
  VALUES(t,ar,d.amount,paid_at,'transfer','MXN',actor) RETURNING id INTO p;
  INSERT INTO public.billing_payment_complements(tenant_id,finance_invoice_id,finance_payment_id,cfdi_id,amount,payment_date,status)
  VALUES(t,ar,p,rep,d.amount,paid_at,'ready');
 END LOOP;
 grant_result:=pg_temp.worker('rep','issue');
 PERFORM pg_temp.ok((grant_result->>'send_remote')::boolean,'qualified REP claims both payments');
 PERFORM pg_temp.worker('rep','identified',jsonb_build_object('lease',grant_result->>'lease','provider_id','synthetic-rep'));
 path:=t||'/billing_cfdi/'||rep||'/fiscal-production/invoice.xml';
 INSERT INTO storage.objects(bucket_id,name) VALUES('tenant-documents',path);
 PERFORM pg_temp.ok((pg_temp.worker('rep','verified',jsonb_build_object('lease',grant_result->>'lease','provider_id','synthetic-rep',
  'path',path,'sha256',repeat('b',64),'bytes',200,'uuid','40404040-0000-4000-8000-000000000000','stamped_at','2026-11-30T12:00:00'))->>'ok')::boolean,
  'REP becomes issued only with verified artifact');
END $$;
SELECT pg_temp.ok((SELECT count(*)=2 AND sum(amount)=87 FROM public.billing_payment_complements
 WHERE cfdi_id=pg_temp.id('rep') AND status='issued'),'both payment applications retained');

INSERT INTO private.wls_facturama_cancel_approvals(cfdi_id,approved_by,approved_until,approval_reference,motive,replacement_cfdi_id)
VALUES(pg_temp.id('original'),pg_temp.id('actor'),now()+interval '10 minutes','synthetic only','01',pg_temp.id('replacement'));
SELECT pg_temp.ok(pg_temp.worker('original','cancel')->>'error'='active_rep_requires_reconciliation','cannot strand an issued REP');
INSERT INTO private.wls_facturama_cancel_approvals(cfdi_id,approved_by,approved_until,approval_reference,motive)
VALUES(pg_temp.id('rep'),pg_temp.id('actor'),now()+interval '10 minutes','synthetic only','02');
DO $$
DECLARE worker_lease jsonb;
BEGIN
 worker_lease:=pg_temp.worker('rep','cancel');
 PERFORM pg_temp.ok((worker_lease->>'send_remote')::boolean,'approved REP cancellation can run once');
 PERFORM pg_temp.ok((pg_temp.worker('rep','cancelled',jsonb_build_object('lease',worker_lease->>'lease',
  'provider_id',worker_lease->>'provider_id','uuid',worker_lease->>'fiscal_uuid'))->>'ok')::boolean,'REP cancellation persisted');
END $$;
DO $$
DECLARE worker_lease jsonb;
BEGIN
 worker_lease:=pg_temp.worker('original','cancel');
 PERFORM pg_temp.ok((worker_lease->>'send_remote')::boolean AND worker_lease->>'motive'='01'
  AND worker_lease->>'replacement_uuid'='20202020-0000-4000-8000-000000000000','verified substitution required');
 PERFORM pg_temp.worker('original','release',jsonb_build_object('lease',worker_lease->>'lease'));
 worker_lease:=pg_temp.worker('original','cancel');
 PERFORM pg_temp.ok((worker_lease->>'send_remote')::boolean=false,'cancel retry reads only');
 PERFORM pg_temp.ok((pg_temp.worker('original','cancelled',jsonb_build_object('lease',worker_lease->>'lease',
  'provider_id',worker_lease->>'provider_id','uuid',worker_lease->>'fiscal_uuid'))->>'ok')::boolean,'confirmed cancellation saved');
END $$;
SELECT pg_temp.ok(pg_temp.worker('original','status')->>'status'='cancelled','cancelled terminal');
SELECT pg_temp.ok((SELECT count(*)=6 FROM public.fiscal_requests WHERE tenant_id=pg_temp.id('tenant')),'four issues and two cancellations');
SELECT pg_temp.ok((SELECT count(*)=2 AND sum(amount)=87 FROM public.finance_payments
 WHERE tenant_id=pg_temp.id('tenant')),'fiscal cancellation preserves finance payments');
SELECT pg_temp.ok(NOT has_function_privilege('authenticated','public.rpc_wls_fiscal_production_work(uuid,uuid,uuid,uuid,text,text,jsonb)','EXECUTE'),
 'service worker is unavailable to ordinary callers');
SELECT 'WLS_FISCAL_PRODUCTION_SQL=PASS';
ROLLBACK;
