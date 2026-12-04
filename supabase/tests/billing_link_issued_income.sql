\set ON_ERROR_STOP on
-- Disposable local DB only. All identities, grants, rows and objects roll back.
BEGIN;
CREATE FUNCTION pg_temp.ok(v boolean,label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF v IS DISTINCT FROM true THEN RAISE EXCEPTION 'delivery assertion: %',label; END IF;
 PERFORM set_config('d.assertions',(COALESCE(NULLIF(current_setting('d.assertions',true),''),'0')::int+1)::text,true);
END $$;
CREATE FUNCTION pg_temp.actor(u uuid,c uuid DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 PERFORM set_config('request.jwt.claim.sub',COALESCE(u::text,''),true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated',
 'iss','https://synthetic-access.invalid/auth/v1','user_metadata',jsonb_build_object('financial_full',true))::text,true);
 PERFORM set_config('request.headers',CASE WHEN c IS NULL THEN '{}' ELSE jsonb_build_object('x-rotero-scope','company','x-rotero-company-id',c) END::text,true);
END $$;
SET LOCAL ROLE rotero_company_access_owner;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.companies,public.membership_company_access,
 public.membership_company_capabilities,private.financial_principal_bindings TO postgres;
RESET ROLE;
SET LOCAL ROLE rotero_operations_read_owner;
GRANT SELECT,INSERT ON private.operation_company_classification_events TO postgres;
RESET ROLE;
SET LOCAL ROLE rotero_finance_scope_owner;
GRANT SELECT,INSERT ON private.finance_invoices_company_evidence,private.billing_documents_company_evidence TO postgres;
RESET ROLE;
CREATE FUNCTION pg_temp.resolve(root text,entity uuid,c uuid) RETURNS void LANGUAGE plpgsql AS $$
DECLARE t uuid;e uuid;ledger text;idcol text;
BEGIN
 IF root NOT IN('operations','finance_invoices','billing_documents') THEN RAISE EXCEPTION 'fixture root'; END IF;
 EXECUTE format('SELECT tenant_id FROM public.%I WHERE id=$1',root) INTO t USING entity;
 ledger:=CASE root WHEN 'operations' THEN 'operation_company_classification_events' ELSE root||'_company_evidence' END;
 idcol:=CASE root WHEN 'operations' THEN 'operation_id' ELSE 'entity_id' END;
 EXECUTE format('INSERT INTO private.%I(tenant_id,%I,company_id,decision,evidence_kind,evidence_reference,recorded_by)
 VALUES($1,$2,$3,''resolved'',''verified_source_record'',''synthetic-only'',$4) RETURNING id',ledger,idcol)
 INTO e USING t,entity,c,current_setting('d.u')::uuid;
 EXECUTE format('UPDATE public.%I SET company_id=$1,company_classification_status=''resolved'',company_classification_event_id=$2 WHERE id=$3',root)
 USING c,e,entity;
END $$;
DO $fixtures$
DECLARE t uuid; a uuid; b uuid; operator_id uuid := gen_random_uuid(); accountant uuid := gen_random_uuid();
 partial uuid := gen_random_uuid(); binding uuid; binding_b uuid; op uuid; ref text; e uuid; fiscal_uuid uuid := gen_random_uuid();
 cfdi uuid; cancelled uuid; doc uuid; receivable uuid; file_id uuid; xml_bytes bytea;
 customer uuid; other_customer uuid;
BEGIN
 INSERT INTO public.tenants(name,slug) VALUES('Synthetic multifolio','multifolio-local') RETURNING id INTO t;
 INSERT INTO auth.users(id,email) SELECT id,id||'@example.test' FROM unnest(ARRAY[operator_id,accountant,partial]) AS ids(id);
 INSERT INTO public.memberships(tenant_id,user_id,role)
 VALUES(t,operator_id,'operator'),(t,accountant,'finance'),(t,partial,'finance');
 INSERT INTO public.companies(tenant_id,display_name,legal_name,rfc_normalized,status)
 VALUES(t,'Synthetic Łukasz Dvořák 東京 '||repeat('大阪 ',36)||'END COMPANY',
  'Synthetic A','AAA010101AA1','active') RETURNING id INTO a;
 INSERT INTO public.companies(tenant_id,display_name,legal_name,rfc_normalized,status)
 VALUES(t,'B','Synthetic B','BBB010101BB1','active') RETURNING id INTO b;
 INSERT INTO private.delivery_tenant_cutovers(tenant_id,enabled,approval_reference,approved_by)
 VALUES(t,true,'synthetic-only',accountant);
 INSERT INTO public.membership_company_access(tenant_id,user_id,company_id,granted_by)
 SELECT t,id,a,accountant FROM unnest(ARRAY[operator_id,accountant,partial]) AS ids(id);
 INSERT INTO private.financial_principal_bindings(tenant_id,user_id,principal_code,identity_kind,
  identity_issuer,approval_reference,verified_by,verified_at)
 VALUES(t,accountant,'approved_financial_01','verified_human','https://synthetic-access.invalid/auth/v1',
  'synthetic-only',accountant,now()-interval '1 minute') RETURNING id INTO binding;
 INSERT INTO public.membership_company_capabilities(tenant_id,user_id,company_id,capability_code,financial_binding_id,approval_reference,granted_by)
 SELECT t,user_id,a,cap,CASE WHEN cap IN ('financial.full.read','export.financial') THEN binding END,'synthetic-only',accountant
 FROM (VALUES(operator_id,'operations.read'),(operator_id,'operations.transition'),
  (accountant,'financial.full.read'),(accountant,'finance.write'),(accountant,'billing.document.read'),
  (accountant,'billing.multifolio.link'),(accountant,'operations.read'),(accountant,'receivables.read'),(accountant,'receivables.collect'),
  (accountant,'export.financial'),(partial,'finance.write')) AS grants(user_id,cap);
 INSERT INTO public.membership_company_access(tenant_id,user_id,company_id,granted_by) VALUES(t,partial,b,accountant);
 INSERT INTO private.financial_principal_bindings(tenant_id,user_id,principal_code,identity_kind,
  identity_issuer,approval_reference,verified_by,verified_at)
 VALUES(t,partial,'approved_financial_02','verified_human','https://synthetic-access.invalid/auth/v1',
  'synthetic-only',accountant,now()-interval '1 minute') RETURNING id INTO binding_b;
 INSERT INTO public.membership_company_capabilities(tenant_id,user_id,company_id,capability_code,
  financial_binding_id,approval_reference,granted_by)
 SELECT t,partial,b,cap,CASE WHEN cap='financial.full.read' THEN binding_b END,'synthetic-only',accountant
 FROM unnest(ARRAY['financial.full.read','finance.write','billing.document.read','billing.multifolio.link']) AS grants(cap);
 INSERT INTO public.customers(tenant_id,display_name,tax_id) VALUES(t,'Synthetic customer','CCC010101CC1') RETURNING id INTO customer;
 INSERT INTO public.customers(tenant_id,display_name,tax_id) VALUES(t,'Other customer','DDD010101DD1') RETURNING id INTO other_customer;
 PERFORM set_config('d.u',accountant::text,true);
 FOREACH ref IN ARRAY ARRAY['A1','A2','B1','A10','A3','A4','a1'] LOOP
  INSERT INTO public.operations(tenant_id,customer_id,reference_code,status) VALUES(t,CASE WHEN ref IN ('A10','a1') THEN other_customer ELSE customer END,ref,CASE WHEN ref='A3' THEN 'planned' ELSE 'delivered' END) RETURNING id INTO op;
  PERFORM pg_temp.resolve('operations',op,CASE WHEN ref='B1' THEN b ELSE a END);
  IF ref<>'a1' THEN PERFORM set_config('d.'||lower(ref),op::text,true); END IF;
 END LOOP;
 INSERT INTO public.operation_billing(tenant_id,operation_id,status) VALUES(t,current_setting('d.a2')::uuid,'draft');

 INSERT INTO public.billing_cfdis(tenant_id,uuid,rfc_emisor,rfc_receptor,receptor_name,subtotal,total,status,issued_at,fiscal_status,fiscal_stamped_at)
 VALUES(t,fiscal_uuid::text,'AAA010101AA1','CCC010101CC1',
  'Synthetic Łukasz Dvořák 東京 '||chr(131072)||' '||repeat('測',110)||' END CUSTOMER',
  100,116,'timbrado',now(),'stamped',now()) RETURNING id INTO cfdi;
 INSERT INTO public.billing_cfdis(tenant_id,uuid,rfc_emisor,rfc_receptor,subtotal,total,status,issued_at,fiscal_status,fiscal_stamped_at,fiscal_cancelled_at)
 VALUES(t,gen_random_uuid()::text,'AAA010101AA1','CCC010101CC1',100,116,'cancelado',now(),'cancelled',now(),now()) RETURNING id INTO cancelled;
 FOR op IN SELECT id FROM public.billing_cfdis WHERE id IN(cfdi,cancelled) LOOP
  INSERT INTO private.delivery_classification_events(tenant_id,entity_table,entity_id,company_id,evidence_reference,recorded_by)
  VALUES(t,'billing_cfdis',op,a,'synthetic-only',accountant) RETURNING id INTO e;
  UPDATE public.billing_cfdis SET company_id=a,company_classification_status='resolved',company_classification_event_id=e WHERE id=op;
 END LOOP;

 xml_bytes:=convert_to(format(
  '<cfdi:Comprobante xmlns:cfdi="http://www.sat.gob.mx/cfd/4" xmlns:tfd="http://www.sat.gob.mx/TimbreFiscalDigital" Version="4.0" TipoDeComprobante="I" Moneda="MXN" Total="116.00">
   <cfdi:Emisor Rfc="AAA010101AA1"/><cfdi:Receptor Rfc="CCC010101CC1"/>
   <cfdi:Conceptos><cfdi:Concepto Descripcion="Servicio sintético"/></cfdi:Conceptos>
   <cfdi:Complemento><tfd:TimbreFiscalDigital UUID="%s"/></cfdi:Complemento>
   </cfdi:Comprobante>',fiscal_uuid),'UTF8');
 INSERT INTO public.document_files(tenant_id,storage_bucket,storage_path,file_name,mime_type,size_bytes,checksum_sha256,
  file_kind,source_module,source_entity_type,source_entity_id,status)
 VALUES(t,'tenant-documents',t||'/billing/'||cfdi||'/synthetic.xml','synthetic.xml','application/xml',octet_length(xml_bytes),
  encode(sha256(xml_bytes),'hex'),'fiscal_xml','billing','billing_cfdi',cfdi,'active') RETURNING id INTO file_id;
 INSERT INTO private.delivery_classification_events(tenant_id,entity_table,entity_id,company_id,access_class,evidence_reference,recorded_by)
 VALUES(t,'document_files',file_id,a,'financial','synthetic-only',accountant) RETURNING id INTO e;
 UPDATE public.document_files SET company_id=a,company_classification_status='resolved',company_classification_event_id=e,access_class='financial'
 WHERE id=file_id;
 UPDATE public.billing_cfdis SET xml_document_file_id=file_id WHERE id=cfdi;

 INSERT INTO public.billing_documents(tenant_id,customer_id,linked_cfdi_id,status,subtotal,total,created_by)
 VALUES(t,customer,cfdi,'stamped',100,116,accountant) RETURNING id INTO doc;
 PERFORM pg_temp.resolve('billing_documents',doc,a);
 INSERT INTO public.finance_invoices(tenant_id,customer_id,direction,counterparty_name,reference,amount,currency,status,linked_cfdi_id,billing_document_id,created_by)
 VALUES(t,customer,'ar','Synthetic customer','MULTIFOLIO-AR',116,'MXN','open',cfdi,doc,accountant) RETURNING id INTO receivable;
 PERFORM pg_temp.resolve('finance_invoices',receivable,a);

 PERFORM set_config('d.t',t::text,true); PERFORM set_config('d.a',a::text,true);
 PERFORM set_config('d.b',b::text,true);
 PERFORM set_config('d.operator',operator_id::text,true); PERFORM set_config('d.partial',partial::text,true);
 PERFORM set_config('d.cfdi',cfdi::text,true); PERFORM set_config('d.cancelled',cancelled::text,true);
 PERFORM set_config('d.doc',doc::text,true); PERFORM set_config('d.ar',receivable::text,true);
 PERFORM set_config('d.f',file_id::text,true);
 INSERT INTO public.operation_billing(tenant_id,operation_id,status,linked_cfdi_id)
 VALUES(t,current_setting('d.a4')::uuid,'draft',cancelled);
 PERFORM set_config('d.xml',encode(xml_bytes,'base64'),true);
END $fixtures$;

CREATE FUNCTION pg_temp.id(name text) RETURNS uuid LANGUAGE sql STABLE AS $$
 SELECT current_setting('d.'||name)::uuid
$$;
CREATE FUNCTION pg_temp.link(invoice text,names text[],xml_base64 text DEFAULT current_setting('d.xml')) RETURNS jsonb LANGUAGE sql AS $$
 SELECT public.rpc_delivery_confirm_income_links(pg_temp.id('t'),pg_temp.id(invoice),
  ARRAY(SELECT pg_temp.id(name) FROM unnest(names) AS items(name)),xml_base64,0)
$$;
CREATE FUNCTION pg_temp.review(names text[], invoice text DEFAULT 'cfdi') RETURNS jsonb LANGUAGE sql AS $$
 SELECT public.rpc_delivery_review_issued_income(pg_temp.id('t'),pg_temp.id(invoice),names,
  CASE WHEN names IS NOT NULL THEN current_setting('d.xml') END)
$$;
CREATE FUNCTION pg_temp.confirm_review(items jsonb) RETURNS jsonb LANGUAGE sql AS $$
 SELECT public.rpc_delivery_confirm_income_links(pg_temp.id('t'),pg_temp.id('cfdi'),
  ARRAY(SELECT (item->>'operation_id')::uuid FROM jsonb_array_elements(items->'results') item WHERE item->>'status'='ready'),
  current_setting('d.xml'),(items->>'revision')::bigint)
$$;
CREATE FUNCTION pg_temp.close_operation(name text) RETURNS jsonb LANGUAGE sql AS $$
 SELECT public.rpc_delivery_operation_action(pg_temp.id('t'),pg_temp.id(name),'transition','{"to_status":"closed"}',
  gen_random_uuid(),(public.rpc_delivery_operation_workflow(pg_temp.id('t'),pg_temp.id(name))->>'workflow_revision')::bigint)
$$;
CREATE FUNCTION pg_temp.expect(actual jsonb,expected jsonb,label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 IF NOT COALESCE(actual @> expected,false) THEN RAISE EXCEPTION '%: expected %, got %',label,expected,actual; END IF;
 PERFORM pg_temp.ok(true,label);
END $$;

-- MULTIFOLIO_FIXTURE_END
SELECT pg_temp.ok(NOT has_function_privilege('authenticated','public.rpc_delivery_link_issued_income(uuid,uuid,uuid[],text)','EXECUTE')
 AND NOT has_function_privilege('anon','public.rpc_delivery_link_issued_income(uuid,uuid,uuid[],text)','EXECUTE')
 AND NOT has_function_privilege('service_role','public.rpc_delivery_link_issued_income(uuid,uuid,uuid[],text)','EXECUTE')
 AND has_function_privilege('authenticated','public.rpc_delivery_review_issued_income(uuid,uuid,text[],text)','EXECUTE')
 AND NOT has_function_privilege('anon','public.rpc_delivery_review_issued_income(uuid,uuid,text[],text)','EXECUTE')
 AND NOT has_function_privilege('service_role','public.rpc_delivery_review_issued_income(uuid,uuid,text[],text)','EXECUTE')
 AND NOT has_function_privilege('authenticated','private.delivery_issued_income_links(uuid,uuid,uuid[],text[],text,boolean)','EXECUTE'),
 'public grants restricted and private implementation closed');
SET LOCAL ROLE authenticated;
SELECT pg_temp.actor(pg_temp.id('operator'),pg_temp.id('a'));
SELECT pg_temp.expect(pg_temp.close_operation('a1'),'{"error":"billing_not_issued"}','first folio denied before link');
SELECT pg_temp.expect(pg_temp.close_operation('a2'),'{"error":"billing_not_issued"}','second folio denied before link');
SELECT pg_temp.expect(pg_temp.link('cfdi',ARRAY['a1','a2']),'{"error":"unauthorized"}','operator cannot link invoice');
SELECT pg_temp.actor(pg_temp.id('partial'),pg_temp.id('a'));
SELECT pg_temp.expect(pg_temp.link('cfdi',ARRAY['a1','a2']),'{"error":"unauthorized"}','finance role and write alone insufficient');
SELECT pg_temp.expect(pg_temp.review(NULL),'{"error":"unauthorized"}','finance role and write cannot read link context');
SELECT pg_temp.actor(pg_temp.id('u'),pg_temp.id('a'));
SELECT pg_temp.expect(pg_temp.link('cancelled',ARRAY['a1','a2']),'{"error":"multifolio_under_review"}','cancelled invoice rejected');
SELECT pg_temp.expect(pg_temp.review(NULL,'cancelled'),'{"error":"multifolio_under_review"}','cancelled invoice cannot be selected for linking');
SELECT pg_temp.expect(pg_temp.review(NULL),jsonb_build_object('xml_file_id',pg_temp.id('f')),'eligible invoice returns authorized XML identity');
SELECT pg_temp.ok(pg_temp.review(NULL)->'links'='[]'::jsonb,'empty prior links read before confirmation');
SELECT pg_temp.expect(public.rpc_get_fiscal_readiness(pg_temp.id('cfdi')),'{"fiscal_status":"stamped"}',
 'existing Facturacion detail recognises this invoice as emitted');
SELECT pg_temp.expect(public.rpc_delivery_file_download(pg_temp.id('t'),pg_temp.id('f')),
 jsonb_build_object('id',pg_temp.id('f')),'existing private download authorizes the registered XML');
DO $$ BEGIN
 PERFORM set_config('d.review',pg_temp.review(ARRAY['A1','A2','A10','B1','A3','A4','a1',' A1'])::text,true);
END $$;
SELECT pg_temp.ok(current_setting('d.review')::jsonb->'results'=jsonb_build_array(
 jsonb_build_object('folio','A1','operation_id',pg_temp.id('a1'),'status','ready','reason',NULL),
 jsonb_build_object('folio','A2','operation_id',pg_temp.id('a2'),'status','ready','reason',NULL),
 jsonb_build_object('folio','A10','operation_id',NULL,'status','rejected','reason','operation_customer_mismatch'),
 jsonb_build_object('folio','B1','operation_id',NULL,'status','rejected','reason','folio_not_available'),
 jsonb_build_object('folio','A3','operation_id',NULL,'status','rejected','reason','operation_not_delivered'),
 jsonb_build_object('folio','A4','operation_id',NULL,'status','rejected','reason','billing_link_conflict'),
 jsonb_build_object('folio','a1','operation_id',NULL,'status','rejected','reason','operation_customer_mismatch'),
 jsonb_build_object('folio',' A1','operation_id',NULL,'status','rejected','reason','folio_not_available')
 ),'review lists eligible folios without XML concept numbers and every denial without disclosing other-company IDs');
SELECT pg_temp.expect(pg_temp.link('cfdi',ARRAY['a1','b1']),'{"error":"unauthorized"}','other company denied');
SELECT pg_temp.expect(pg_temp.link('cfdi',ARRAY['a1','a10']),'{"error":"operation_customer_mismatch"}','wrong customer in same company denied');
SELECT pg_temp.expect(pg_temp.link('cfdi',ARRAY['a1','a1']),'{"error":"invalid_payload"}','duplicate selection rejected');
SELECT pg_temp.expect(pg_temp.link('cfdi',ARRAY['a1','a2'],encode(convert_to('<altered/>','UTF8'),'base64')),
 '{"error":"xml_integrity_mismatch"}','substituted XML rejected');
RESET ROLE;
SELECT pg_temp.ok(NOT EXISTS(SELECT FROM public.operation_billing WHERE tenant_id=pg_temp.id('t') AND status='issued'),
 'denied batches have no partial link');
SELECT pg_temp.ok(NOT EXISTS(SELECT FROM public.audit_log WHERE tenant_id=pg_temp.id('t') AND action='operation_income_invoice_linked'),
 'denials have no success audits');

SAVEPOINT ambiguous_receivable;
DO $duplicate$
DECLARE duplicate_id uuid;
BEGIN
 INSERT INTO public.finance_invoices(tenant_id,direction,counterparty_name,reference,amount,currency,status,billing_document_id)
 VALUES(pg_temp.id('t'),'ar','Synthetic customer','DUPLICATE-AR',116,'MXN','open',pg_temp.id('doc')) RETURNING id INTO duplicate_id;
 PERFORM pg_temp.resolve('finance_invoices',duplicate_id,pg_temp.id('a'));
END $duplicate$;
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect(pg_temp.link('cfdi',ARRAY['a1','a2']),'{"error":"single_receivable_required"}',
 'second active receivable rejected even when connected through document only');
SELECT pg_temp.expect(pg_temp.review(NULL),'{"error":"single_receivable_required"}','ambiguous balance blocks invoice selection');
SELECT 'BILLING_MULTIFOLIO_DUPLICATE_AR=PASS';
ROLLBACK TO SAVEPOINT ambiguous_receivable;
RELEASE SAVEPOINT ambiguous_receivable;

SET LOCAL ROLE authenticated;
SELECT pg_temp.expect(pg_temp.confirm_review(current_setting('d.review')::jsonb),'{"success":true,"linked_count":2}',
 'confirm links only the two ready operations from mixed review');
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT pg_temp.ok(pg_temp.review(NULL)->'links' @> '[{"folio":"A1"},{"folio":"A2"}]'::jsonb,
 'fresh invoice context reloads the two persisted folios without XML or review state');
SELECT pg_temp.ok((pg_temp.review(ARRAY['A1','A2'])->'results') @> '[{"folio":"A1","status":"already_linked"},{"folio":"A2","status":"already_linked"}]'::jsonb,
 'review after reload distinguishes the existing links');
SELECT pg_temp.expect(pg_temp.link('cfdi',ARRAY['a2','a1']),'{"success":true,"linked_count":0}','retry is idempotent');
RESET ROLE;

-- Read the glyphs actually drawn by Tj in each line, in PDF text order.
CREATE FUNCTION pg_temp.annex_text(pdf text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE fonts jsonb := '{}'; glyphs jsonb; font text[]; glyph text[]; run text[];
 code text; unicode_code int; cp int; offset_index int; words text := '';
BEGIN
 FOR font IN SELECT regexp_matches(pdf,'/F([0-9]+) ([0-9]+) 0 R','g') LOOP
  IF fonts ? font[1] THEN CONTINUE; END IF;
  code := substring(pdf FROM chr(10)||font[2]||' 0 obj'||chr(10)||'[^\n]+/ToUnicode ([0-9]+) 0 R');
  glyphs := '{}';
  FOR glyph IN SELECT regexp_matches(split_part(split_part(pdf,chr(10)||code||' 0 obj'||chr(10),2),'endobj',1),
   '^<([a-f0-9]{2})> <([a-f0-9]{4,8})>$','gn') LOOP
   unicode_code := ('x'||left(glyph[2],4))::bit(16)::int;
   cp := CASE WHEN length(glyph[2])=4 THEN unicode_code ELSE
    (unicode_code-55296)*1024+(('x'||right(glyph[2],4))::bit(16)::int-56320)+65536 END;
   glyphs := glyphs||jsonb_build_object(glyph[1],chr(cp));
  END LOOP;
  fonts := fonts||jsonb_build_object(font[1],glyphs);
 END LOOP;
 FOR run IN SELECT regexp_matches(pdf,'/F([0-9]+) 11 Tf <([a-f0-9]+)> Tj','g') LOOP
  FOR offset_index IN 1..length(run[2]) BY 2 LOOP
   words := words||(fonts->run[1]->>substring(run[2] FROM offset_index FOR 2));
  END LOOP;
 END LOOP;
 RETURN words;
END $$;
CREATE FUNCTION pg_temp.annex_state() RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object(
  'revisions',(SELECT jsonb_agg(to_jsonb(r)-'pdf' ORDER BY revision) FROM private.multifolio_revisions r WHERE cfdi_id=pg_temp.id('cfdi')),
  'company',(SELECT to_jsonb(c) FROM public.companies c WHERE id=pg_temp.id('a')),
  'links',(SELECT jsonb_agg(b ORDER BY operation_id) FROM public.operation_billing b WHERE tenant_id=pg_temp.id('t')),
  'invoices',(SELECT jsonb_agg(i ORDER BY id) FROM public.finance_invoices i WHERE tenant_id=pg_temp.id('t')),
  'payments',(SELECT jsonb_agg(p ORDER BY id) FROM public.finance_payments p WHERE tenant_id=pg_temp.id('t')),
  'documents',(SELECT jsonb_agg(d ORDER BY id) FROM public.billing_documents d WHERE tenant_id=pg_temp.id('t')),
  'cfdis',(SELECT jsonb_agg(f ORDER BY id) FROM public.billing_cfdis f WHERE tenant_id=pg_temp.id('t')),
  'audit',(SELECT jsonb_agg(a ORDER BY id) FROM public.audit_log a WHERE tenant_id=pg_temp.id('t')))
$$;
SELECT pg_temp.ok((SELECT count(*)=1 AND count(pdf)=0 FROM private.multifolio_revisions WHERE cfdi_id=pg_temp.id('cfdi')),
 'one saved revision before first generation');
SELECT set_config('d.annex_before',pg_temp.annex_state()::text,true) IS NOT NULL;
SET LOCAL ROLE authenticated;
SELECT set_config('d.annex_first',
 public.rpc_delivery_download_income_annex(pg_temp.id('t'),pg_temp.id('cfdi'))::text,true) IS NOT NULL;
SELECT set_config('d.annex_second',
 public.rpc_delivery_download_income_annex(pg_temp.id('t'),pg_temp.id('cfdi'),1)::text,true) IS NOT NULL;
RESET ROLE;
SELECT pg_temp.ok((current_setting('d.annex_first')::jsonb->>'revision')::int=1
 AND current_setting('d.annex_first')::jsonb=current_setting('d.annex_second')::jsonb,
 'latest and pinned downloads return revision 1 and identical bytes');
WITH downloads AS (
 SELECT convert_from(decode(current_setting(key)::jsonb->>'pdf_base64','base64'),'UTF8') AS pdf
 FROM unnest(ARRAY['d.annex_first','d.annex_second']) AS cases(key)
), written AS (
 SELECT details FROM private.multifolio_revisions WHERE cfdi_id=pg_temp.id('cfdi') AND revision=1
)
SELECT pg_temp.ok(count(*)=2 AND bool_and(left(pdf,8)='%PDF-1.4' AND
 pg_temp.annex_text(pdf) LIKE ('%Empresa: '||(details->>'company')||'Cliente: '||(details->>'customer')
  ||'Factura (serie y folio): %Revisión: 1Folios internos de operaciónA1A2')),
 'both downloads draw the complete saved Unicode names, revision and folios in order')
FROM downloads CROSS JOIN written;
SELECT pg_temp.ok(regexp_count(convert_from(decode(
 current_setting('d.annex_first')::jsonb->>'pdf_base64','base64'),'UTF8'),'48 [0-9]+ Tm')>11,
 'long saved headers use extra lines within the page layout');
SELECT pg_temp.ok((SELECT count(*)=1 AND count(pdf)=1 AND bool_and(
 encode(pdf,'base64')=current_setting('d.annex_first')::jsonb->>'pdf_base64')
 FROM private.multifolio_revisions WHERE cfdi_id=pg_temp.id('cfdi')),
 'exactly one stored PDF for the revision');
SELECT pg_temp.ok(pg_temp.annex_state()=current_setting('d.annex_before')::jsonb,
 'generation and download leave the snapshot, links, original CFDI, document, balances, payments and audit unchanged');
SELECT pg_temp.ok(NOT has_table_privilege('authenticated','private.multifolio_annex_glyphs','SELECT')
 AND NOT has_table_privilege('authenticated','private.multifolio_annex_glyphs','UPDATE')
 AND NOT has_function_privilege('authenticated','private.multifolio_render_pdf(jsonb,bigint)','EXECUTE'),
 'the glyph table and raw renderer remain private');
SELECT 'BILLING_MULTIFOLIO_UNICODE_ANNEX=PASS';
SET LOCAL ROLE authenticated;
SELECT pg_temp.actor(pg_temp.id('partial'),pg_temp.id('b'));
SELECT pg_temp.expect(public.rpc_delivery_download_income_annex(pg_temp.id('t'),pg_temp.id('cfdi')),
 '{"error":"unauthorized"}','full Finance user from a different company cannot download annex');
SELECT pg_temp.actor(pg_temp.id('u'),pg_temp.id('a'));
SELECT pg_temp.expect(public.rpc_delivery_correct_income_link(pg_temp.id('t'),pg_temp.id('cfdi'),pg_temp.id('a2'),
 ARRAY[]::uuid[],'synthetic correction',current_setting('d.xml'),0),'{"error":"stale_multifolio_revision"}','stale correction denied');
SAVEPOINT valid_correction;
SELECT pg_temp.expect(public.rpc_delivery_correct_income_link(pg_temp.id('t'),pg_temp.id('cfdi'),pg_temp.id('a2'),
 ARRAY[]::uuid[],'synthetic correction',current_setting('d.xml'),1),'{"success":true,"revision":2}','unpaid delivered folio corrected');
SELECT pg_temp.ok((pg_temp.review(NULL)->'links') @> '[{"folio":"A1"}]' AND jsonb_array_length(pg_temp.review(NULL)->'links')=1,'other folio remains linked');
SELECT pg_temp.expect(public.rpc_delivery_download_income_annex(pg_temp.id('t'),pg_temp.id('cfdi'),1),'{"revision":1}','old annex revision still private and available');
ROLLBACK TO SAVEPOINT valid_correction;
RELEASE SAVEPOINT valid_correction;
SELECT pg_temp.actor(pg_temp.id('operator'),pg_temp.id('a'));
SELECT pg_temp.expect(pg_temp.close_operation('a1'),'{"success":true}','first folio closes through normal workflow');
SELECT pg_temp.expect(pg_temp.close_operation('a2'),'{"success":true}','second folio closes through normal workflow');
SELECT pg_temp.expect(public.rpc_delivery_download_income_annex(pg_temp.id('t'),pg_temp.id('cfdi')),'{"error":"unauthorized"}','operator denied annex');
SELECT pg_temp.ok(NOT(public.rpc_delivery_operational_billing(pg_temp.id('t'),pg_temp.id('a1'))
 ?| ARRAY['billing_reference','linked_cfdi_id','amount','finance_invoice_id']),'operator billing status does not expose invoice or amount');
SELECT pg_temp.actor(pg_temp.id('u'),pg_temp.id('a'));
SELECT pg_temp.expect(pg_temp.link('cfdi',ARRAY['a1','a2']),'{"success":true,"linked_count":0}','retry after normal close is idempotent');
SELECT pg_temp.ok((SELECT sum((row->>'billed')::int)=2 AND sum((row->>'closed')::int)=2
 FROM jsonb_array_elements(public.rpc_reports_tanda1(pg_temp.id('t'),NULL,NULL)->'weekly') row),
 'Tanda 1 counts the two operations once each');
SELECT pg_temp.ok((WITH results AS (
 SELECT public.rpc_list_finance_invoices(pg_temp.id('t'),'{"search":"MULTIFOLIO-AR","direction":"ar","currency":"MXN","limit":200}'::jsonb) listed)
 SELECT jsonb_array_length(listed->'items')=1 AND (listed->'items'->0->>'amount')::numeric=116 FROM results),
 'Finance view and CSV data source return the single canonical receivable at its original amount');
RESET ROLE;
SELECT pg_temp.ok((SELECT count(*)=2 AND bool_and(status='issued' AND linked_cfdi_id=pg_temp.id('cfdi')
 AND issued_by=pg_temp.id('u') AND NOT admin_close_override) FROM public.operation_billing WHERE tenant_id=pg_temp.id('t') AND status='issued'),
 'two links share the same CFDI without override');
SELECT pg_temp.ok((SELECT count(*)=2 AND bool_and(status='closed') FROM public.operations WHERE id IN(pg_temp.id('a1'),pg_temp.id('a2'))),
 'both normal closes persist');
SELECT pg_temp.ok((SELECT count(*)=1 FROM public.billing_cfdis WHERE tenant_id=pg_temp.id('t') AND id<>pg_temp.id('cancelled')),
 'one canonical live CFDI remains');
SELECT pg_temp.ok((SELECT count(*)=1 AND bool_and(id=pg_temp.id('doc') AND total=116)
 FROM public.billing_documents WHERE tenant_id=pg_temp.id('t')),'one original income document and no supplier document');
SELECT pg_temp.ok((SELECT count(*)=1 AND bool_and(id=pg_temp.id('ar') AND direction='ar' AND amount=116 AND status='open')
 FROM public.finance_invoices WHERE tenant_id=pg_temp.id('t')),'one original balance and no payables');
SELECT pg_temp.ok(NOT EXISTS(SELECT FROM public.finance_payments WHERE tenant_id=pg_temp.id('t')),'linking and closing post no payments');
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect(public.rpc_delivery_record_receivable_payment(pg_temp.id('t'),jsonb_build_object(
 'invoice_id',pg_temp.id('ar'),'amount',16,'currency','MXN','method','transfer')),'{"success":true}','authorized collection posts one partial payment');
SELECT pg_temp.expect(public.rpc_delivery_correct_income_link(pg_temp.id('t'),pg_temp.id('cfdi'),pg_temp.id('a2'),
 ARRAY[]::uuid[],'accounting follow-up',current_setting('d.xml'),1),'{"success":true,"under_review":true}','closed and collected invoice opens review without unlinking');
SELECT pg_temp.expect(public.rpc_delivery_income_accounting_review(pg_temp.id('t'),pg_temp.id('cfdi')),'{"pending":true}','review reached from Billing');
SELECT pg_temp.expect(public.rpc_delivery_record_receivable_payment(pg_temp.id('t'),jsonb_build_object(
 'invoice_id',pg_temp.id('ar'),'amount',1,'currency','MXN','method','transfer')),'{"error":"multifolio_under_review"}','no new payment while under review');
SELECT pg_temp.expect(public.rpc_delivery_resolve_income_review(pg_temp.id('t'),pg_temp.id('cfdi'),NULL,NULL,'synthetic resolution without ledger changes'),
 '{"success":true}','explicit reconciliation completes review');
RESET ROLE;
UPDATE public.billing_cfdis SET fiscal_status='cancellation_requested' WHERE id=pg_temp.id('cfdi');
UPDATE public.billing_cfdis SET fiscal_status='cancelled',status='cancelado',fiscal_cancelled_at=now()
 WHERE id=pg_temp.id('cfdi');
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect(public.rpc_delivery_income_accounting_review(pg_temp.id('t'),pg_temp.id('cfdi')),'{"pending":true,"reason":"cfdi_cancelled"}',
 'confirmed cancellation reopens accounting review');
SELECT pg_temp.expect(public.rpc_delivery_record_receivable_payment(pg_temp.id('t'),jsonb_build_object(
 'invoice_id',pg_temp.id('ar'),'amount',1,'currency','MXN','method','transfer')),'{"error":"multifolio_under_review"}','collection is blocked after confirmed cancellation');
RESET ROLE;
SELECT pg_temp.ok((SELECT count(*)=1 AND sum(amount)=16 FROM public.finance_payments WHERE tenant_id=pg_temp.id('t') AND invoice_id=pg_temp.id('ar')),
 'original payment is retained exactly once');
SELECT pg_temp.ok((SELECT amount=116 AND status='open' FROM public.finance_invoices WHERE id=pg_temp.id('ar')),
 'no automatic balance adjustment or new receivable');
SELECT pg_temp.ok((SELECT count(*)=3 FROM private.multifolio_review_events WHERE cfdi_id=pg_temp.id('cfdi')),
 'initial review, resolution and cancellation preserve separate audit events');
SELECT pg_temp.ok((SELECT count(*)=2 AND count(DISTINCT entity_id)=2 AND bool_and(
 entity_id IN(pg_temp.id('a1'),pg_temp.id('a2')) AND actor_user_id=pg_temp.id('u')
 AND metadata=jsonb_build_object('cfdi_id',pg_temp.id('cfdi'),'finance_invoice_id',pg_temp.id('ar')))
 FROM public.audit_log WHERE tenant_id=pg_temp.id('t') AND action='operation_income_invoice_linked'),'one audit per folio with actor and canonical references');
-- A reconciled replacement keeps the canonical receivable and its payment.
DO $replacement$
DECLARE t uuid:=pg_temp.id('t'); c uuid:=pg_temp.id('a'); u uuid:=pg_temp.id('u');
 old_f public.billing_cfdis%ROWTYPE; customer uuid; doc uuid; f uuid; next_f uuid;
 event uuid; next_uuid uuid:=gen_random_uuid(); bytes bytea;
BEGIN
 SELECT * INTO old_f FROM public.billing_cfdis WHERE id=pg_temp.id('cfdi');
 SELECT customer_id INTO customer FROM public.finance_invoices WHERE id=pg_temp.id('ar');
 INSERT INTO public.billing_cfdis(tenant_id,uuid,rfc_emisor,rfc_receptor,subtotal,total,status,issued_at,fiscal_status,fiscal_stamped_at)
 VALUES(t,next_uuid::text,old_f.rfc_emisor,old_f.rfc_receptor,100,116,'timbrado',now(),'stamped',now()) RETURNING id INTO next_f;
 INSERT INTO private.delivery_classification_events(tenant_id,entity_table,entity_id,company_id,evidence_reference,recorded_by)
 VALUES(t,'billing_cfdis',next_f,c,'synthetic-only',u) RETURNING id INTO event;
 UPDATE public.billing_cfdis SET company_id=c,company_classification_status='resolved',company_classification_event_id=event WHERE id=next_f;
 bytes:=convert_to(format(
 '<cfdi:Comprobante xmlns:cfdi="http://www.sat.gob.mx/cfd/4" xmlns:tfd="http://www.sat.gob.mx/TimbreFiscalDigital" Version="4.0" TipoDeComprobante="I" Moneda="MXN" Total="116.00">
  <cfdi:CfdiRelacionados TipoRelacion="04"><cfdi:CfdiRelacionado UUID="%s"/></cfdi:CfdiRelacionados>
  <cfdi:Emisor Rfc="%s"/><cfdi:Receptor Rfc="%s"/><cfdi:Complemento><tfd:TimbreFiscalDigital UUID="%s"/></cfdi:Complemento>
 </cfdi:Comprobante>',old_f.uuid,old_f.rfc_emisor,old_f.rfc_receptor,next_uuid),'UTF8');
 INSERT INTO public.document_files(tenant_id,storage_bucket,storage_path,file_name,mime_type,size_bytes,checksum_sha256,
  file_kind,source_module,source_entity_type,source_entity_id,status)
 VALUES(t,'tenant-documents',t||'/billing/'||next_f||'/synthetic.xml','synthetic.xml','application/xml',octet_length(bytes),
  encode(sha256(bytes),'hex'),'fiscal_xml','billing','billing_cfdi',next_f,'active') RETURNING id INTO f;
 INSERT INTO private.delivery_classification_events(tenant_id,entity_table,entity_id,company_id,access_class,evidence_reference,recorded_by)
 VALUES(t,'document_files',f,c,'financial','synthetic-only',u) RETURNING id INTO event;
 UPDATE public.document_files SET company_id=c,company_classification_status='resolved',company_classification_event_id=event,access_class='financial' WHERE id=f;
 UPDATE public.billing_cfdis SET xml_document_file_id=f WHERE id=next_f;
 INSERT INTO public.billing_documents(tenant_id,customer_id,linked_cfdi_id,status,subtotal,total,created_by)
 VALUES(t,customer,next_f,'stamped',100,116,u) RETURNING id INTO doc;
 PERFORM pg_temp.resolve('billing_documents',doc,c);
 UPDATE public.finance_invoices SET linked_cfdi_id=next_f,billing_document_id=doc WHERE id=pg_temp.id('ar');
 PERFORM set_config('d.replacement',next_f::text,true);
 PERFORM set_config('d.replacement_uuid',next_uuid::text,true);
 PERFORM set_config('d.replacement_xml',encode(bytes,'base64'),true);
END $replacement$;
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect(public.rpc_delivery_find_income_replacement(pg_temp.id('t'),pg_temp.id('cfdi'),pg_temp.id('replacement_uuid')),
 jsonb_build_object('id',pg_temp.id('replacement')),'substitute located by its scoped fiscal UUID');
SELECT pg_temp.expect(public.rpc_delivery_resolve_income_review(pg_temp.id('t'),pg_temp.id('cfdi'),pg_temp.id('replacement'),
 current_setting('d.xml'),'synthetic reconciled substitution'),'{"error":"xml_integrity_mismatch"}','original XML cannot stand in for the substitute');
SELECT pg_temp.expect(public.rpc_delivery_resolve_income_review(pg_temp.id('t'),pg_temp.id('cfdi'),pg_temp.id('replacement'),
 current_setting('d.replacement_xml'),'synthetic reconciled substitution'),'{"success":true}','verified substitute recorded after accounting reconciliation');
SELECT pg_temp.expect(public.rpc_delivery_resolve_income_review(pg_temp.id('t'),pg_temp.id('cfdi'),pg_temp.id('replacement'),
 current_setting('d.replacement_xml'),'synthetic reconciled substitution'),'{"success":true}','substitution retry is idempotent');
RESET ROLE;
SELECT pg_temp.ok((SELECT count(*)=1 AND sum(amount)=116 FROM public.finance_invoices WHERE tenant_id=pg_temp.id('t'))
 AND (SELECT count(*)=1 AND sum(amount)=16 FROM public.finance_payments WHERE invoice_id=pg_temp.id('ar')),
 'the substitute adds neither receivables nor payments');
SELECT pg_temp.ok((SELECT count(*)=4 FROM private.multifolio_review_events WHERE cfdi_id=pg_temp.id('cfdi'))
 AND (SELECT count(*)=2 FROM public.operation_billing WHERE tenant_id=pg_temp.id('t') AND linked_cfdi_id=pg_temp.id('cfdi') AND status='issued'),
 'substitution retains the original operational links and adds one review event');
SELECT 'BILLING_MULTIFOLIO_ASSERTIONS='||current_setting('d.assertions');
ROLLBACK;
DO $$ BEGIN
 IF EXISTS(SELECT FROM public.tenants WHERE slug='multifolio-local') THEN RAISE EXCEPTION 'local fixtures remained'; END IF;
END $$;
